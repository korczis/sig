//! The C ABI a browser or Node host calls, on `wasm32-unknown-unknown` only. No binding
//! generator: the majordomus-core pattern.
//!
//! ```text
//!   ptr = sig_alloc(len); write request JSON at ptr
//!   out = sig_eval(ptr, len)        // -> [status u8][len u32 LE][bytes]
//!   status 0: bytes are the answer JSON;  status 1: bytes are the error text
//!   sig_free(ptr, len); sig_free(out, 5 + bytes_len)
//! ```

use std::alloc::{alloc, dealloc, Layout};

#[no_mangle]
pub extern "C" fn sig_contract() -> u32 {
    crate::CONTRACT
}

#[no_mangle]
pub extern "C" fn sig_alloc(len: usize) -> *mut u8 {
    let layout = Layout::from_size_align(len.max(1), 1).expect("a byte layout");
    // SAFETY: the layout has a non-zero size.
    unsafe { alloc(layout) }
}

/// # Safety
/// `ptr` must come from [`sig_alloc`] or [`sig_eval`] with exactly `len` bytes, freed once.
#[no_mangle]
pub unsafe extern "C" fn sig_free(ptr: *mut u8, len: usize) {
    dealloc(
        ptr,
        Layout::from_size_align(len.max(1), 1).expect("a byte layout"),
    );
}

/// # Safety
/// `ptr..ptr+len` must be readable memory this module handed out.
#[no_mangle]
pub unsafe extern "C" fn sig_eval(ptr: *const u8, len: usize) -> *mut u8 {
    let input = std::slice::from_raw_parts(ptr, len);
    let (status, payload) = match std::str::from_utf8(input) {
        Ok(text) => match crate::eval(text) {
            Ok(answer) => (0u8, answer.into_bytes()),
            Err(e) => (1u8, e.into_bytes()),
        },
        Err(e) => (1u8, e.to_string().into_bytes()),
    };
    let out = sig_alloc(5 + payload.len());
    *out = status;
    std::ptr::copy_nonoverlapping((payload.len() as u32).to_le_bytes().as_ptr(), out.add(1), 4);
    std::ptr::copy_nonoverlapping(payload.as_ptr(), out.add(5), payload.len());
    out
}
