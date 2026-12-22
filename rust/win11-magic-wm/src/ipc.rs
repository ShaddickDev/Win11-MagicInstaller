//! Fast, zero-leak Windows Named Pipe IPC (`\\.\pipe\Win11MagicWM`).
//! Lets Bar.cs, Menu.cs, Set-Bar.ps1, Set-Theme.ps1, and CLI send instant commands (< 1ms).
#![cfg(windows)]

use std::ptr::{null, null_mut};
use std::sync::mpsc::{self, Receiver, Sender};
use std::thread;

use windows_sys::Win32::Foundation::{INVALID_HANDLE_VALUE, MAX_PATH};
use windows_sys::Win32::Storage::FileSystem::{
    CreateFileW, FlushFileBuffers, ReadFile, WriteFile, FILE_GENERIC_READ, FILE_GENERIC_WRITE,
    OPEN_EXISTING, PIPE_ACCESS_DUPLEX,
};
use windows_sys::Win32::System::Pipes::{
    ConnectNamedPipe, CreateNamedPipeW, DisconnectNamedPipe, PIPE_READMODE_MESSAGE,
    PIPE_TYPE_MESSAGE, PIPE_UNLIMITED_INSTANCES, PIPE_WAIT,
};
use windows_sys::Win32::UI::WindowsAndMessaging::PostMessageW;

use crate::win32::{to_wide, SafeHandle, WinId};

pub const PIPE_NAME: &str = r"\\.\pipe\Win11MagicWM";
pub const WM_APP_IPC: u32 = 0x8001;

pub struct IpcRequest {
    pub command: String,
    pub reply: Sender<String>,
}

/// Spawns a single lightweight background thread listening on `\\.\pipe\Win11MagicWM`.
/// Every incoming command is forwarded to the Win32 UI thread via `WM_APP_IPC` so all
/// window state stays strictly single-threaded with zero mutex contention!
pub fn start_pipe_server(ui_hwnd: WinId) -> Receiver<IpcRequest> {
    let (tx, rx) = mpsc::channel::<IpcRequest>();
    let _ = thread::Builder::new()
        .name("wm-ipc".to_string())
        .spawn(move || {
            let name_w = to_wide(PIPE_NAME);
            loop {
                let raw_pipe = unsafe {
                    CreateNamedPipeW(
                        name_w.as_ptr(),
                        PIPE_ACCESS_DUPLEX,
                        PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT,
                        PIPE_UNLIMITED_INSTANCES,
                        4096,
                        4096,
                        200,
                        null(),
                    )
                };
                if raw_pipe == INVALID_HANDLE_VALUE || raw_pipe.is_null() {
                    thread::sleep(std::time::Duration::from_millis(250));
                    continue;
                }
                let pipe = SafeHandle(raw_pipe);
                let connected = unsafe { ConnectNamedPipe(pipe.0, null_mut()) } != 0;
                // ERROR_PIPE_CONNECTED (535) also means client already connected before ConnectNamedPipe
                let err = unsafe { windows_sys::Win32::Foundation::GetLastError() };
                if !connected && err != 535 {
                    continue;
                }
                let mut buf = [0u8; MAX_PATH as usize * 4];
                let mut n_read = 0u32;
                let ok = unsafe {
                    ReadFile(
                        pipe.0,
                        buf.as_mut_ptr(),
                        buf.len() as u32,
                        &mut n_read,
                        null_mut(),
                    )
                };
                if ok != 0 && n_read > 0 {
                    let cmd = String::from_utf8_lossy(&buf[..n_read as usize]).trim().to_string();
                    if !cmd.is_empty() {
                        let (rtx, rrx) = mpsc::channel::<String>();
                        if tx.send(IpcRequest { command: cmd.clone(), reply: rtx }).is_ok() {
                            unsafe {
                                PostMessageW(ui_hwnd as windows_sys::Win32::Foundation::HWND, WM_APP_IPC, 0, 0);
                            }
                            let resp = rrx
                                .recv_timeout(std::time::Duration::from_millis(1200))
                                .unwrap_or_else(|_| "ok".to_string());
                            let mut written = 0u32;
                            unsafe {
                                WriteFile(
                                    pipe.0,
                                    resp.as_ptr(),
                                    resp.len() as u32,
                                    &mut written,
                                    null_mut(),
                                );
                                FlushFileBuffers(pipe.0);
                            }
                            if cmd.eq_ignore_ascii_case("quit") {
                                unsafe {
                                    DisconnectNamedPipe(pipe.0);
                                }
                                break;
                            }
                        }
                    }
                }
                unsafe {
                    DisconnectNamedPipe(pipe.0);
                }
            }
        });
    rx
}

/// Sends a single command to the running `win11-magic-wm` daemon over Named Pipe and returns its reply.
pub fn send_command(cmd: &str) -> Result<String, String> {
    let name_w = to_wide(PIPE_NAME);
    let h = SafeHandle(unsafe {
        CreateFileW(
            name_w.as_ptr(),
            FILE_GENERIC_READ | FILE_GENERIC_WRITE,
            0,
            null(),
            OPEN_EXISTING,
            0,
            null_mut(),
        )
    });
    if !h.is_valid() {
        return Err("Win11 Magic WM is not running".to_string());
    }
    let bytes = cmd.as_bytes();
    let mut written = 0u32;
    let ok = unsafe { WriteFile(h.0, bytes.as_ptr(), bytes.len() as u32, &mut written, null_mut()) };
    if ok == 0 {
        return Err("Failed to send command".to_string());
    }
    let mut buf = vec![0u8; 65536];
    let mut n_read = 0u32;
    let _ = unsafe { ReadFile(h.0, buf.as_mut_ptr(), buf.len() as u32, &mut n_read, null_mut()) };
    Ok(String::from_utf8_lossy(&buf[..n_read as usize]).trim().to_string())
}
