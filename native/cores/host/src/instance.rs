// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Creator-thread VM ownership and separately synchronized audio.
use crate::abi::*;
use std::mem::size_of;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::{Mutex, MutexGuard, TryLockError};
use std::thread::{self, ThreadId};

pub struct OwnerInstance<S, A> {
    owner: ThreadId,
    state: Mutex<S>,
    audio: A,
}

impl<S, A> OwnerInstance<S, A> {
    pub fn into_raw(state: S, audio: A) -> *mut UrgalCoreInstance {
        Box::into_raw(Box::new(Self {
            owner: thread::current().id(),
            state: Mutex::new(state),
            audio,
        }))
        .cast()
    }

    /// # Safety
    /// `instance` is null or the caller keeps the allocation from this exact
    /// type's `into_raw` alive for the returned guard's entire lifetime.
    pub unsafe fn owner_state<'a>(
        instance: *mut UrgalCoreInstance,
        cleanup: bool,
    ) -> Result<MutexGuard<'a, S>, i32> {
        if instance.is_null() {
            return Err(URGAL_CORE_ERR_INVALID_ARG);
        }
        let raw = instance.cast::<Self>();
        // Only the immutable thread identity can be accessed from any thread.
        if *unsafe { &*core::ptr::addr_of!((*raw).owner) } != thread::current().id() {
            return Err(URGAL_CORE_ERR_INVALID_ARG);
        }
        match unsafe { &*core::ptr::addr_of!((*raw).state) }.try_lock() {
            Ok(state) => Ok(state),
            Err(TryLockError::Poisoned(poisoned)) if cleanup => Ok(poisoned.into_inner()),
            Err(TryLockError::Poisoned(_)) => Err(URGAL_CORE_ERR_INTERNAL),
            Err(TryLockError::WouldBlock) => Err(URGAL_CORE_ERR_INVALID_ARG),
        }
    }

    /// # Safety
    /// The allocation must remain live for the call and have the exact type.
    pub unsafe fn owner_call(
        instance: *mut UrgalCoreInstance,
        f: impl FnOnce(&mut S) -> Result<(), i32>,
    ) -> i32 {
        catch_unwind(AssertUnwindSafe(|| {
            let mut state = unsafe { Self::owner_state(instance, false) }?;
            f(&mut state)
        }))
        .unwrap_or(Err(URGAL_CORE_ERR_INTERNAL))
        .map_or_else(|code| code, |_| URGAL_CORE_OK)
    }

    /// # Safety
    /// The caller is the creator thread and no guard, audio reference, or
    /// other invocation or external lease is outstanding; exact live type.
    pub unsafe fn drop_instance(instance: *mut UrgalCoreInstance) {
        drop(unsafe { Box::from_raw(instance.cast::<Self>()) });
    }
}

impl<S, A: Send + Sync> OwnerInstance<S, A> {
    /// # Safety
    /// Exact live allocation; caller ensures no concurrent destruction for
    /// the entire returned reference lifetime. Never accesses VM state.
    pub unsafe fn audio_ref<'a>(instance: *mut UrgalCoreInstance) -> Result<&'a A, i32> {
        if instance.is_null() {
            return Err(URGAL_CORE_ERR_INVALID_ARG);
        }
        Ok(unsafe { &*core::ptr::addr_of!((*instance.cast::<Self>()).audio) })
    }
}

/// # Safety
/// Pointer is null or points to a readable initialized leading u32 size;
/// subsequent use of the full struct requires the advertised memory.
pub unsafe fn check_struct<T>(ptr: *const T) -> Result<(), i32> {
    if ptr.is_null() {
        return Err(URGAL_CORE_ERR_INVALID_ARG);
    }
    if (unsafe { ptr.cast::<u32>().read() } as usize) < size_of::<T>() {
        return Err(URGAL_CORE_ERR_ABI_MISMATCH);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        rc::Rc,
        sync::atomic::{AtomicUsize, Ordering},
    };

    #[test]
    fn owner_state_need_not_be_send_and_audio_is_independent() {
        type I = OwnerInstance<Rc<usize>, AtomicUsize>;
        let p = I::into_raw(Rc::new(8), AtomicUsize::new(0));
        let addr = p as usize;
        assert_eq!(
            unsafe {
                I::owner_call(p, |s| {
                    assert_eq!(**s, 8);
                    assert_eq!(I::owner_call(p, |_| Ok(())), URGAL_CORE_ERR_INVALID_ARG);
                    std::thread::spawn(move || {
                        let p = addr as *mut UrgalCoreInstance;
                        assert_eq!(I::owner_call(p, |_| Ok(())), URGAL_CORE_ERR_INVALID_ARG);
                        I::audio_ref(p).unwrap().fetch_add(3, Ordering::Relaxed);
                    })
                    .join()
                    .unwrap();
                    Ok(())
                })
            },
            URGAL_CORE_OK
        );
        assert_eq!(
            unsafe { I::audio_ref(p).unwrap() }.load(Ordering::Relaxed),
            3
        );
        unsafe { I::drop_instance(p) };
    }

    #[test]
    fn panic_is_contained_and_cleanup_can_recover_poison() {
        type I = OwnerInstance<(), ()>;
        let p = I::into_raw((), ());
        assert_eq!(
            unsafe { I::owner_call(p, |_| panic!("test panic")) },
            URGAL_CORE_ERR_INTERNAL
        );
        assert_eq!(
            unsafe { I::owner_call(p, |_| Ok(())) },
            URGAL_CORE_ERR_INTERNAL
        );
        assert!(unsafe { I::owner_state(p, true) }.is_ok());
        unsafe { I::drop_instance(p) };
    }
}
