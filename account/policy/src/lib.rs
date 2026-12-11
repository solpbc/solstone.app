mod policy;
pub use policy::{classify, external_domain};

#[cfg(target_arch = "wasm32")]
mod wasm {
    use std::cell::RefCell;
    thread_local! {
        static BUFFER: RefCell<[u8;8192]> = const {RefCell::new([0;8192])};
    }
    #[unsafe(no_mangle)]
    pub extern "C" fn buffer() -> *mut u8 {
        BUFFER.with_borrow_mut(|v| v.as_mut_ptr())
    }
    #[unsafe(no_mangle)]
    pub extern "C" fn classify(length: usize, domain: bool) -> usize {
        BUFFER.with_borrow_mut(|buf| {
            if length > 1024 {
                return 0;
            }
            let Ok(input) = std::str::from_utf8(&buf[..length]) else {
                return 0;
            };
            let result = if domain {
                serde_json::json!({"domain":super::external_domain(input)})
            } else {
                super::classify(input)
            }
            .to_string();
            buf[..length].fill(0);
            if result.len() > buf.len() {
                return 0;
            }
            buf[..result.len()].copy_from_slice(result.as_bytes());
            result.len()
        })
    }
}
