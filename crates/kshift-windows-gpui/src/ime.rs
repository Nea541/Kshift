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

    #[derive(Clone, Copy, Debug, Eq, PartialEq)]
    pub enum Owner {
        Search,
        Editor,
        Workspace,
    }

    #[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
    enum Session {
        #[default]
        Idle,
        Active,
        AwaitingResult,
        Ended,
        Retired,
    }

    #[derive(Clone, Copy, Debug, Eq, PartialEq)]
    enum ResultSource {
        Composition,
        Characters,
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
        owner: Cell<Option<Owner>>,
        session: Cell<Session>,
        result_source: Cell<Option<ResultSource>>,
        // Preserve physical-key provenance across commit/end and auto-repeat.
        // A new non-repeat press of the same scan code establishes new ownership.
        ime_keys: RefCell<HashSet<u16>>,
    }

    impl Protocol {
        pub fn owner(&self) -> Option<Owner> {
            self.owner.get()
        }

        /// Changing the focused control fences off result-only messages from
        /// the previous owner, even if it had not drawn a mark or sent START.
        pub fn focus(&self, owner: Option<Owner>) -> bool {
            if self
                .owner
                .replace(owner)
                .is_some_and(|old| Some(old) != owner)
            {
                self.retire()
            } else {
                false
            }
        }

        pub fn start(&self) {
            if self.owner().is_some() {
                self.session.set(Session::Active);
                self.result_source.set(None);
            }
        }

        pub fn composition(
            &self,
            result: bool,
            preedit: bool,
            cancel: bool,
        ) -> [Option<Composition>; 2] {
            let session = self.session.get();
            if self.owner().is_none() || matches!(session, Session::Ended | Session::Retired) {
                return [None, None];
            }
            if cancel {
                return [Some(Composition::Cancel), None];
            }
            let result = result && self.result_source.get() != Some(ResultSource::Characters);
            if result {
                self.result_source.set(Some(ResultSource::Composition));
            }
            if preedit {
                self.session.set(Session::Active);
            } else if result && session == Session::AwaitingResult {
                self.session.set(Session::Ended);
            }
            // Applying the old segment first puts the next mark at the new caret.
            [
                result.then_some(Composition::Result),
                preedit.then_some(Composition::Preedit),
            ]
        }

        pub fn ime_char(&self) -> bool {
            let source = self.result_source.get();
            let session = self.session.get();
            if self.owner().is_none()
                || session == Session::Retired
                || source == Some(ResultSource::Composition)
                || (session == Session::Ended && source != Some(ResultSource::Characters))
            {
                return false;
            }
            self.result_source.set(Some(ResultSource::Characters));
            if session == Session::AwaitingResult {
                self.session.set(Session::Ended);
            }
            true
        }

        /// Returns whether the owner should clear its remaining mark now.
        pub fn end(&self, result_queued: bool) -> bool {
            let session = self.session.get();
            if self.owner().is_none() || matches!(session, Session::Retired | Session::Ended) {
                return false;
            }
            if result_queued {
                self.session.set(Session::AwaitingResult);
                return false;
            }
            self.session.set(Session::Ended);
            matches!(session, Session::Active | Session::AwaitingResult)
        }

        pub fn retire(&self) -> bool {
            // Keep the fence across END; it is not permission to deliver the
            // old owner's trailing result to a new field in the same HWND.
            matches!(
                self.session.replace(Session::Retired),
                Session::Active | Session::AwaitingResult
            )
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
                if !repeat && self.owner().is_some() {
                    if matches!(self.session.get(), Session::Ended | Session::Retired) {
                        // A fresh native key may produce a direct result without START.
                        self.session.set(Session::Idle);
                    }
                    self.result_source.set(None);
                }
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
            if composing_key
                && matches!(
                    self.session.get(),
                    Session::Active | Session::AwaitingResult
                )
            {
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
            matches!(
                self.session.get(),
                Session::Active | Session::AwaitingResult
            ) || self.ime_keys.borrow().contains(&scan)
        }
    }
}

#[cfg(windows)]
#[path = "windows_ime.rs"]
mod native;
#[cfg(windows)]
pub(super) use native::{install, post_cancel};
