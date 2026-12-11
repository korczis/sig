//! A call bound to its caller and a deadline, ported from `Sig.CallerBoundTask` (a task that
//! dies with its caller) and the yield-or-kill of `Sig.CircuitBreaker.execute_call/4`.
//!
//! [`bounded`] runs the work on its own thread and waits at most `timeout_ms`: a result is
//! returned, a panic is `exception` (the call fails, not the caller), a call past its
//! deadline is `timeout` and its result, should it still arrive, is dropped with the
//! channel. Native only: wasm32 has no threads, and the browser runs the pure core, which
//! never blocks.
//!
//! port: Sig.CallerBoundTask

#[cfg(not(target_arch = "wasm32"))]
use crate::error::Error;

/// Run `work` with a deadline.
#[cfg(not(target_arch = "wasm32"))]
pub fn bounded<T: Send + 'static>(
    timeout_ms: u64,
    work: impl FnOnce() -> Result<T, Error> + Send + 'static,
) -> Result<T, Error> {
    use std::sync::mpsc;
    use std::time::Duration;
    let (tx, rx) = mpsc::channel();
    std::thread::spawn(move || {
        let outcome = std::panic::catch_unwind(std::panic::AssertUnwindSafe(work));
        let _ = tx.send(outcome);
    });
    match rx.recv_timeout(Duration::from_millis(timeout_ms)) {
        Ok(Ok(result)) => result,
        Ok(Err(panic)) => {
            let msg = panic
                .downcast_ref::<&str>()
                .map(|s| s.to_string())
                .or_else(|| panic.downcast_ref::<String>().cloned())
                .unwrap_or_else(|| "panic".into());
            Err(Error::with("exception", msg))
        }
        Err(mpsc::RecvTimeoutError::Timeout) => Err(Error::new("timeout")),
        Err(mpsc::RecvTimeoutError::Disconnected) => Err(Error::new("exit")),
    }
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use super::*;

    #[test]
    fn returns_fails_and_times_out() {
        assert_eq!(bounded(1000, || Ok::<_, Error>(7)).unwrap(), 7);
        assert_eq!(
            bounded(1000, || Err::<(), _>(Error::new("x")))
                .unwrap_err()
                .code,
            "x"
        );
        let prev = std::panic::take_hook();
        std::panic::set_hook(Box::new(|_| {}));
        let e = bounded(1000, || -> Result<(), Error> { panic!("boom") }).unwrap_err();
        std::panic::set_hook(prev);
        assert_eq!(
            (e.code.as_str(), e.detail.as_str()),
            ("exception", Some("boom"))
        );
        let e = bounded(20, || {
            std::thread::sleep(std::time::Duration::from_millis(500));
            Ok::<_, Error>(())
        })
        .unwrap_err();
        assert_eq!(e.code, "timeout");
    }
}
