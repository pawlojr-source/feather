
// MARK: Kwill
//
// Added by Kwill (https://github.com/pawlojr-source/kwill) when it builds this
// library. iOS doesn't let apps send their own multicast traffic, so the function
// above can't be found by the iPhone it runs on. This one leaves announcing the
// host to the app, which uses Bonjour for it, and only runs the pairing itself.

/// Waits for this iPhone to pair with a host that the app announces.
///
/// Blocks until pairing succeeds, fails, or `cancel` is signalled.
///
/// # Arguments
/// * `name` - the name iOS shows for this host
/// * `code` - the six digits to type into Settings, chosen by the app so it can show
///   them before the person leaves it
/// * `ready_callback` - called once with the port, the Bonjour service name and the
///   TXT record as `key=value` lines. Announce `_remotepairing-pairable-host._tcp` then.
/// * `status_callback` - called with 1 when the iPhone connects, 2 when it wants the
///   code, and 3 with a reason when an attempt ends and Kwill waits for another
/// * `context` - passed back to both callbacks, which run on this thread's runtime
/// * `cancel` - a token from `pairable_host_cancel_new`, or NULL
/// * `out_pairing_file` - receives the pairing file on success
///
/// # Safety
/// `name` must be a valid null-terminated string, `cancel` a live token or NULL, and
/// `out_pairing_file` valid and non-null. `context` must outlive the call.
#[unsafe(no_mangle)]
// Kwill's old name, because the library the app downloads was built with it
pub unsafe extern "C" fn quill_pairable_host_accept(
    name: *const c_char,
    code: *const c_char,
    ready_callback: Option<
        extern "C" fn(
            port: u16,
            identifier: *const c_char,
            txt: *const c_char,
            context: *mut c_void,
        ),
    >,
    status_callback: Option<
        extern "C" fn(status: u8, message: *const c_char, context: *mut c_void),
    >,
    context: *mut c_void,
    cancel: *const PairableHostCancel,
    out_pairing_file: *mut *mut RpPairingFileHandle,
) -> *mut IdeviceFfiError {
    if name.is_null() || code.is_null() || out_pairing_file.is_null() {
        return ffi_err!(IdeviceError::FfiInvalidArg);
    }
    let name = match unsafe { CStr::from_ptr(name) }.to_str() {
        Ok(s) => s.to_string(),
        Err(_) => return ffi_err!(IdeviceError::FfiInvalidString),
    };
    let code = match unsafe { CStr::from_ptr(code) }.to_str() {
        Ok(s) if s.len() == 6 && s.bytes().all(|b| b.is_ascii_digit()) => s.to_string(),
        _ => return ffi_err!(IdeviceError::FfiInvalidString),
    };
    let cancel = if cancel.is_null() {
        None
    } else {
        Some(unsafe { &*cancel }.0.clone())
    };
    // kept as a number so it can cross await points
    let context = context as usize;

    let res = run_sync_local(async move {
        if cancel.as_ref().is_some_and(|c| c.is_canceled()) {
            return Err(IdeviceError::CanceledByUser);
        }

        // "::" also takes IPv4, and some networks only have IPv6
        let listener = tokio::net::TcpListener::bind((std::net::Ipv6Addr::UNSPECIFIED, 0))
            .await
            .map_err(|e| IdeviceError::InternalError(format!("bind: {e}")))?;
        let port = listener
            .local_addr()
            .map_err(|e| IdeviceError::InternalError(format!("{e}")))?
            .port();

        let mut pairing_file = RpPairingFile::generate(&name);
        let mut host_info = PairableHostInfo::generate(&name, "Mac17,7");
        host_info.kwill_code = Some(code);
        let txt = host_info
            .mdns_txt_records(&pairing_file.identifier)
            .into_iter()
            .map(|(k, v)| format!("{k}={v}"))
            .collect::<Vec<_>>()
            .join("\n");
        if let Some(cb) = ready_callback
            && let Ok(identifier) = CString::new(pairing_file.identifier.clone())
            && let Ok(txt) = CString::new(txt)
        {
            cb(
                port,
                identifier.as_ptr(),
                txt.as_ptr(),
                context as *mut c_void,
            );
        }

        let report = move |status: u8, message: &str| {
            if let Some(cb) = status_callback
                && let Ok(message) = CString::new(message)
            {
                cb(status, message.as_ptr(), context as *mut c_void);
            }
        };

        let pair = async {
            // the code stays the same between tries, so nobody gets endless guesses
            let mut wrong_codes = 0;
            loop {
                let (stream, _peer) = listener
                    .accept()
                    .await
                    .map_err(|e| IdeviceError::InternalError(format!("accept: {e}")))?;
                report(1, "");

                let wants_code = Arc::new(Semaphore::new(0));
                let did_ask = wants_code.clone();
                let mut host =
                    PairableHost::new(RpPairingSocket::new_device(stream), host_info.clone());
                let conversation = host.accept(&mut pairing_file, |_| async move {
                    report(2, "");
                    did_ask.add_permits(1);
                });
                tokio::pin!(conversation);

                // a connection that says nothing must not keep the real one waiting
                let result = tokio::select! {
                    biased;
                    r = &mut conversation => Some(r),
                    _ = wants_code.acquire() => None,
                    _ = tokio::time::sleep(Duration::from_secs(15)) => {
                        report(3, "the iPhone connected but didn't answer");
                        continue;
                    }
                };
                let (result, asked) = match result {
                    Some(r) => (r, false),
                    None => (conversation.await, true),
                };
                match result {
                    Ok(_) => return Ok::<_, IdeviceError>(()),
                    Err(e) => {
                        if asked {
                            wrong_codes += 1;
                        }
                        if wrong_codes >= 5 {
                            return Err(e);
                        }
                        report(3, &format!("{e}"));
                    }
                }
            }
        };

        let result = match cancel {
            Some(c) => {
                tokio::select! {
                    biased;
                    _ = c.canceled() => Err(IdeviceError::CanceledByUser),
                    r = pair => r,
                }
            }
            None => pair.await,
        };
        result.map(|_| pairing_file)
    });

    match res {
        Ok(file) => {
            unsafe { *out_pairing_file = Box::into_raw(Box::new(RpPairingFileHandle(file))) };
            null_mut()
        }
        Err(e) => ffi_err!(e),
    }
}
