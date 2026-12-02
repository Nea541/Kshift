//! Text-input provenance lost by GPUI 0.2.2's generic callback. The Windows
//! adapter marks synchronous native deliveries; an untagged callback is plain
//! text, including GPUI's simulated printable-key fallback.

use std::cell::Cell;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub(super) enum Delivery {
    Plain,
    Result,
    DeadKey,
}

thread_local! { static DELIVERY: Cell<Delivery> = const { Cell::new(Delivery::Plain) }; }

pub(super) fn delivery() -> Delivery {
    DELIVERY.get()
}

// Other platforms supply their native text through GPUI without this HWND adapter.
pub(super) fn permits_marked_commit(dead_key: bool) -> bool {
    !cfg!(any(windows, test)) || dead_key || delivery() == Delivery::Result
}

#[cfg(any(windows, test))]
pub(super) fn deliver<T>(kind: Delivery, f: impl FnOnce() -> T) -> T {
    struct Restore(Delivery);
    impl Drop for Restore {
        fn drop(&mut self) {
            DELIVERY.set(self.0);
        }
    }
    let _restore = Restore(DELIVERY.replace(kind));
    f()
}

#[cfg(any(windows, test))]
pub(super) mod protocol {
    use std::cell::{Cell, RefCell};
    use std::collections::HashSet;

    #[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
    enum Session {
        #[default]
        Idle,
        Active,
        Retired,
    }

    #[derive(Clone, Copy, Debug, Eq, PartialEq)]
    pub enum Composition {
        Result,
        Preedit,
        Cancel,
    }

    #[derive(Clone, Copy, Debug, Eq, PartialEq)]
    pub enum KeyRoute {
        Application,
        TranslateIme,
        Suppress,
    }

    #[derive(Default)]
    pub struct Protocol {
        session: Cell<Session>,
        // Preserve physical-key provenance across commit/end and auto-repeat.
        // A new non-repeat press of the same scan code establishes new ownership.
        ime_keys: RefCell<HashSet<u16>>,
    }

    impl Protocol {
        pub fn start(&self) {
            self.session.set(Session::Active);
        }

        pub fn composition(
            &self,
            result: bool,
            preedit: bool,
            cancel: bool,
        ) -> [Option<Composition>; 2] {
            if self.session.get() != Session::Active {
                return [None, None];
            }
            if cancel {
                return [Some(Composition::Cancel), None];
            }
            // A result is for the preceding preedit; the new preedit starts
            // at the resulting caret. GPUI 0.2.2 does the inverse if forwarded together.
            [
                result.then_some(Composition::Result),
                preedit.then_some(Composition::Preedit),
            ]
        }

        pub fn end(&self) -> bool {
            self.session.replace(Session::Idle) == Session::Active
        }

        pub fn retire(&self) -> bool {
            if self.session.get() == Session::Active {
                self.session.set(Session::Retired);
                true
            } else {
                false
            }
        }

        pub fn retired(&self) -> bool {
            self.session.get() == Session::Retired
        }

        pub fn key_down(
            &self,
            scan: u16,
            repeat: bool,
            process_key: bool,
            composing_key: bool,
        ) -> KeyRoute {
            let mut owned = self.ime_keys.borrow_mut();
            if process_key {
                owned.insert(scan);
                return if self.retired() {
                    KeyRoute::Suppress
                } else {
                    KeyRoute::TranslateIme
                };
            }
            if !repeat {
                owned.remove(&scan);
            }
            if composing_key && self.session.get() == Session::Active {
                owned.insert(scan);
                // Match GPUI's composing-key path even when the IME did
                // not remap a candidate key to VK_PROCESSKEY. Any plain
                // character produced by translation is suppressed separately.
                KeyRoute::TranslateIme
            } else if owned.contains(&scan) {
                KeyRoute::Suppress
            } else {
                KeyRoute::Application
            }
        }

        pub fn suppress_char(&self, scan: u16) -> bool {
            self.session.get() == Session::Active || self.ime_keys.borrow().contains(&scan)
        }
    }
}

#[cfg(windows)]
#[path = "windows_ime.rs"]
mod native;
#[cfg(windows)]
pub(super) use native::{install, post_cancel};
