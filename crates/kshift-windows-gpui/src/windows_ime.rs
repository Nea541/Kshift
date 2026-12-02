//! Narrow HWND adapter around GPUI 0.2.2. Keep GPUI's rendering, candidate
//! positioning and IMM reads, but preserve the message kind/order and key
//! provenance before GPUI flattens them to generic text and key callbacks.

use std::rc::Rc;

use gpui::Window;
use raw_window_handle::{HasWindowHandle, RawWindowHandle};
use windows::{
    core::w,
    Win32::{
        Foundation::{HWND, LPARAM, LRESULT, WPARAM},
        UI::{
            Input::{
                Ime::{
                    ImmGetContext, ImmNotifyIME, ImmReleaseContext, CPS_CANCEL, GCS_COMPSTR,
                    GCS_RESULTSTR, NI_COMPOSITIONSTR,
                },
                KeyboardAndMouse::{
                    VK_CAPITAL, VK_CONTROL, VK_LWIN, VK_MENU, VK_PROCESSKEY, VK_RWIN, VK_SHIFT,
                },
            },
            Shell::{DefSubclassProc, GetWindowSubclass, RemoveWindowSubclass, SetWindowSubclass},
            WindowsAndMessaging::{
                PeekMessageW, PostMessageW, RegisterWindowMessageW, TranslateMessage, MSG,
                PM_NOREMOVE, PM_NOYIELD, WM_CHAR, WM_DEADCHAR, WM_IME_CHAR, WM_IME_COMPOSITION,
                WM_IME_ENDCOMPOSITION, WM_IME_STARTCOMPOSITION, WM_KEYDOWN, WM_KILLFOCUS,
                WM_NCDESTROY, WM_SYSCHAR, WM_SYSKEYDOWN,
            },
        },
    },
};

use super::{
    deliver,
    protocol::{Composition, KeyRoute, Protocol},
    Delivery,
};

const SUBCLASS_ID: usize = 1;

struct State {
    protocol: Rc<Protocol>,
    cancel_message: u32,
}

fn hwnd(window: &Window) -> Option<HWND> {
    let RawWindowHandle::Win32(handle) = HasWindowHandle::window_handle(window).ok()?.as_raw()
    else {
        return None;
    };
    Some(HWND(handle.hwnd.get() as *mut _))
}

pub(crate) fn install(window: &Window, protocol: Rc<Protocol>) -> bool {
    let Some(hwnd) = hwnd(window) else {
        return false;
    };
    // SAFETY: called on the creating GUI thread with a live GPUI HWND. The
    // installed subclass owns one Rc until WM_NCDESTROY.
    unsafe {
        let cancel_message = RegisterWindowMessageW(w!("Kshift.Ime.CancelRetiredComposition.v1"));
        if cancel_message == 0 {
            return false;
        }
        let data = Rc::into_raw(Rc::new(State {
            protocol,
            cancel_message,
        }));
        if SetWindowSubclass(hwnd, Some(window_proc), SUBCLASS_ID, data as usize).as_bool() {
            true
        } else {
            drop(Rc::from_raw(data));
            false
        }
    }
}

pub(crate) fn post_cancel(window: &Window) {
    let Some(hwnd) = hwnd(window) else { return };
    // SAFETY: both view focus changes and the subclass run on the owner thread.
    // Posting cancellation avoids reentering GPUI while the view is borrowed.
    unsafe {
        let mut data = 0;
        if GetWindowSubclass(hwnd, Some(window_proc), SUBCLASS_ID, Some(&mut data)).as_bool() {
            let state = &*(data as *const State);
            let _ = PostMessageW(Some(hwnd), state.cancel_message, WPARAM(0), LPARAM(0));
        }
    }
}

unsafe extern "system" fn window_proc(
    hwnd: HWND,
    msg: u32,
    wparam: WPARAM,
    lparam: LPARAM,
    id: usize,
    data: usize,
) -> LRESULT {
    // SAFETY: the installed Rc is live on this thread. Take our own reference
    // because forwarding or calling IMM can reenter this proc or destroy HWND.
    unsafe { Rc::increment_strong_count(data as *const State) };
    let state = unsafe { Rc::from_raw(data as *const State) };
    let protocol = &state.protocol;
    let forward = |msg, lparam| unsafe { DefSubclassProc(hwnd, msg, wparam, lparam) };
    if msg == state.cancel_message {
        if protocol.retired() {
            unsafe {
                let context = ImmGetContext(hwnd);
                if !context.is_invalid() {
                    let _ = ImmNotifyIME(context, NI_COMPOSITIONSTR, CPS_CANCEL, 0);
                    let _ = ImmReleaseContext(hwnd, context);
                }
            }
        }
        return LRESULT(0);
    }
    match msg {
        WM_IME_STARTCOMPOSITION => protocol.start(),
        WM_IME_COMPOSITION => {
            let flags = lparam.0 as u32;
            for part in protocol
                .composition(
                    flags & GCS_RESULTSTR.0 != 0,
                    flags & GCS_COMPSTR.0 != 0,
                    flags == 0,
                )
                .into_iter()
                .flatten()
            {
                match part {
                    Composition::Result => deliver(Delivery::Result, || {
                        forward(msg, LPARAM(GCS_RESULTSTR.0 as isize));
                    }),
                    Composition::Preedit => {
                        forward(msg, LPARAM((flags & !GCS_RESULTSTR.0) as isize));
                    }
                    Composition::Cancel => {
                        forward(msg, LPARAM(0));
                    }
                }
            }
            return LRESULT(0);
        }
        WM_IME_ENDCOMPOSITION => {
            if protocol.end(has_queued_result(hwnd)) {
                forward(WM_IME_COMPOSITION, LPARAM(0));
            }
        }
        WM_KILLFOCUS => {
            if protocol.retire() {
                forward(WM_IME_COMPOSITION, LPARAM(0));
                // OS focus is leaving; cancel via a posted message rather than
                // entering the IME while Win32 is rearranging window focus.
                unsafe {
                    let _ = PostMessageW(Some(hwnd), state.cancel_message, WPARAM(0), LPARAM(0));
                }
            }
        }
        WM_IME_CHAR => {
            // Legacy IMEs can deliver a Unicode unit instead of a GCS result.
            // GPUI already joins surrogate pairs on the WM_CHAR path. Tag this
            // delivery as native and never pass it to DefWindowProc a second time.
            if protocol.ime_char() {
                return deliver(Delivery::Result, || forward(WM_CHAR, lparam));
            }
            return LRESULT(0);
        }
        WM_CHAR | WM_SYSCHAR | WM_DEADCHAR if protocol.suppress_char(scan_code(lparam)) => {
            return LRESULT(0);
        }
        WM_DEADCHAR => return deliver(Delivery::DeadKey, || forward(msg, lparam)),
        WM_KEYDOWN | WM_SYSKEYDOWN => {
            let key = wparam.0 as u16;
            let composing_key = msg == WM_KEYDOWN
                && ![VK_SHIFT, VK_CONTROL, VK_MENU, VK_LWIN, VK_RWIN, VK_CAPITAL]
                    .iter()
                    .any(|modifier| modifier.0 == key);
            match protocol.key_down(
                scan_code(lparam),
                lparam.0 & (1 << 30) != 0,
                key == VK_PROCESSKEY.0,
                composing_key,
            ) {
                KeyRoute::Application => {}
                KeyRoute::Suppress => return LRESULT(0),
                KeyRoute::TranslateIme => {
                    // Unlike GPUI, don't first remap VK_PROCESSKEY to Escape/Enter
                    // and dispatch an app KeyDown after a commit/cancel cleared the mark.
                    unsafe {
                        let _ = TranslateMessage(&MSG {
                            hwnd,
                            message: msg,
                            wParam: wparam,
                            lParam: lparam,
                            ..Default::default()
                        });
                    }
                    return LRESULT(0);
                }
            }
        }
        WM_NCDESTROY => unsafe {
            let _ = RemoveWindowSubclass(hwnd, Some(window_proc), id);
            drop(Rc::from_raw(data as *const State));
        },
        _ => {}
    }
    forward(msg, lparam)
}

fn scan_code(lparam: LPARAM) -> u16 {
    ((lparam.0 >> 16) & 0x1ff) as u16
}

/// Some IMM32 devices queue GCS_RESULTSTR after END. As in Chromium/Flutter,
/// check the next queued composition message without consuming it. Also
/// recognize the legacy WM_IME_CHAR path without waiting across a new START.
fn has_queued_result(hwnd: HWND) -> bool {
    let mut next = MSG::default();
    let mode = PM_NOREMOVE | PM_NOYIELD;
    // SAFETY: this is the current thread's live window; `next` is writable.
    unsafe {
        if PeekMessageW(
            &mut next,
            Some(hwnd),
            WM_IME_STARTCOMPOSITION,
            WM_IME_COMPOSITION,
            mode,
        )
        .as_bool()
        {
            return next.message == WM_IME_COMPOSITION
                && next.lParam.0 as u32 & GCS_RESULTSTR.0 != 0;
        }
        PeekMessageW(&mut next, Some(hwnd), WM_IME_CHAR, WM_IME_CHAR, mode).as_bool()
    }
}
