//! Win11 Magic Install WM (Rust) — Seelen UI-inspired, Anti-Cheat-Safe, Zero-Hook Tiling Core.
//!   - Memory-safe Rust with RAII handle cleanup (~3-5 MB RAM, zero memory leaks).
//!   - Zero WH_KEYBOARD_LL / WH_MOUSE_LL / SetWinEventHook global hooks.
//!   - Automatic Anti-Cheat Shield for Valorant (Vanguard), Call of Duty (Ricochet), FACEIT, EAC, BattlEye.
//!   - Native Windows 11 DWM border accents (zero overlay HWNDs).
//!   - 4 layouts (BSP, Tall, Wide, Grid) + Monocle + 10 Workspaces + Scratchpad + Named Pipe IPC.
#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]

mod anticheat;
mod layout;
mod tree;

#[cfg(windows)]
mod hotkeys;
#[cfg(windows)]
mod ipc;
#[cfg(windows)]
mod memory;
#[cfg(windows)]
mod state;
#[cfg(windows)]
mod win32;

#[cfg(windows)]
fn main() {
    use std::cell::RefCell;
    use std::path::Path;
    use std::ptr::{null, null_mut};
    use std::sync::mpsc::Receiver;

    use windows_sys::Win32::Foundation::{
        GetLastError, ERROR_ALREADY_EXISTS, HWND, LPARAM, LRESULT, WPARAM,
    };
    use windows_sys::Win32::System::Threading::{CreateMutexW, SetProcessShutdownParameters};
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        CreateWindowExW, DefWindowProcW, DestroyWindow, DispatchMessageW, GetMessageW, KillTimer,
        PostQuitMessage, RegisterClassW, SetTimer, TranslateMessage, MSG, WM_CLOSE, WM_DESTROY,
        WM_DISPLAYCHANGE, WM_ENDSESSION, WM_HOTKEY, WM_QUERYENDSESSION, WM_TIMER, WNDCLASSW,
        WS_EX_TOOLWINDOW,
    };

    use crate::hotkeys::{dispatch_hotkey, register_all, retry_hotkeys, start_ready, suspend_for_shield, unregister_all};
    use crate::ipc::{send_command, start_pipe_server, IpcRequest, WM_APP_IPC};
    use crate::state::WmState;
    use crate::win32::{to_wide, SafeHandle, WinId};

    let args: Vec<String> = std::env::args().skip(1).collect();
    if let Some(first) = args.first() {
        match first.to_ascii_lowercase().as_str() {
            "--version" | "-v" => {
                println!("win11-magic-wm {}", env!("CARGO_PKG_VERSION"));
                return;
            }
            "cmd" => {
                let joined = args[1..].join(" ");
                match send_command(&joined) {
                    Ok(resp) => {
                        if !resp.is_empty() {
                            println!("{}", resp);
                        }
                    }
                    Err(e) => {
                        eprintln!("{}", e);
                        std::process::exit(1);
                    }
                }
                return;
            }
            "status" => {
                match send_command("status") {
                    Ok(resp) => println!("{}", resp),
                    Err(e) => {
                        eprintln!("{}", e);
                        std::process::exit(1);
                    }
                }
                return;
            }
            "quit" | "stop" => {
                let _ = send_command("quit");
                return;
            }
            _ => {}
        }
    }

    // Single-instance mutex
    let mtx_name = to_wide("Local\\Win11MagicWM");
    let _mtx = SafeHandle(unsafe { CreateMutexW(null(), 1, mtx_name.as_ptr()) });
    if unsafe { GetLastError() } == ERROR_ALREADY_EXISTS {
        let _ = send_command("retile");
        return;
    }

    // Determine scripts directory (same folder as exe, else C:\Windows\Setup\Scripts)
    let scripts_dir = std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|d| d.to_path_buf()))
        .filter(|d| d.join("Set-Bar.ps1").exists())
        .map(|d| d.to_string_lossy().to_string())
        .unwrap_or_else(|| {
            if Path::new(r"C:\Windows\Setup\Scripts").exists() {
                r"C:\Windows\Setup\Scripts".to_string()
            } else {
                ".".to_string()
            }
        });

    struct AppCtx {
        state: WmState,
        ipc_rx: Option<Receiver<IpcRequest>>,
        ticks: u32,
    }

    thread_local! {
        static CTX: RefCell<Option<AppCtx>> = const { RefCell::new(None) };
    }

    const TIMER_ID: usize = 1;

    unsafe extern "system" fn wnd_proc(
        hwnd: HWND,
        msg: u32,
        wparam: WPARAM,
        lparam: LPARAM,
    ) -> LRESULT {
        match msg {
            WM_HOTKEY => {
                CTX.with(|cell| {
                    if let Some(ctx) = cell.borrow_mut().as_mut() {
                        dispatch_hotkey(wparam as i32, &mut ctx.state);
                    }
                });
                0
            }
            WM_TIMER => {
                CTX.with(|cell| {
                    if let Some(ctx) = cell.borrow_mut().as_mut() {
                        ctx.ticks = ctx.ticks.wrapping_add(1);
                        let st = &mut ctx.state;
                        match st.tick(ctx.ticks % 4 == 0) {
                            Some(true) => {
                                suspend_for_shield(hwnd);
                                st.failed_hotkeys.clear();
                            }
                            Some(false) => {
                                unregister_all(hwnd);
                                st.failed_hotkeys = register_all(hwnd, false);
                            }
                            // Every ~4s
                            None if ctx.ticks % 90 == 0 && !st.shield_active && !st.failed_hotkeys.is_empty() => {
                                retry_hotkeys(hwnd, &mut st.failed_hotkeys);
                            }
                            None => {}
                        }
                    }
                });
                0
            }
            WM_APP_IPC => {
                let mut quit_now = false;
                CTX.with(|cell| {
                    if let Some(ctx) = cell.borrow_mut().as_mut() {
                        if let Some(rx) = ctx.ipc_rx.as_ref() {
                            while let Ok(req) = rx.try_recv() {
                                if req.command.eq_ignore_ascii_case("quit") {
                                    let _ = req.reply.send("bye".to_string());
                                    quit_now = true;
                                } else {
                                    let resp = ctx.state.handle_command(&req.command);
                                    let _ = req.reply.send(resp);
                                }
                            }
                        }
                    }
                });
                if quit_now {
                    DestroyWindow(hwnd);
                }
                0
            }
            WM_DISPLAYCHANGE => {
                CTX.with(|cell| {
                    if let Some(ctx) = cell.borrow_mut().as_mut() {
                        ctx.state.refresh_monitors();
                    }
                });
                0
            }
            WM_QUERYENDSESSION => {
                CTX.with(|cell| {
                    if let Some(ctx) = cell.borrow_mut().as_mut() {
                        ctx.state.begin_shutdown();
                    }
                });
                1
            }
            WM_ENDSESSION => {
                // 0: another program stopped the shutdown
                if wparam == 0 {
                    CTX.with(|cell| {
                        if let Some(ctx) = cell.borrow_mut().as_mut() {
                            ctx.state.cancel_shutdown();
                        }
                    });
                }
                0
            }
            WM_CLOSE => {
                CTX.with(|cell| {
                    if let Some(ctx) = cell.borrow_mut().as_mut() {
                        ctx.state.restore_all_on_exit();
                    }
                });
                DestroyWindow(hwnd);
                0
            }
            WM_DESTROY => {
                KillTimer(hwnd, TIMER_ID);
                unregister_all(hwnd);
                CTX.with(|cell| {
                    if let Some(ctx) = cell.borrow_mut().as_mut() {
                        ctx.state.restore_all_on_exit();
                    }
                });
                PostQuitMessage(0);
                0
            }
            _ => DefWindowProcW(hwnd, msg, wparam, lparam),
        }
    }

    let cls_name = to_wide("Win11MagicWmHost");
    let wc = WNDCLASSW {
        style: 0,
        lpfnWndProc: Some(wnd_proc),
        cbClsExtra: 0,
        cbWndExtra: 0,
        hInstance: null_mut(),
        hIcon: null_mut(),
        hCursor: null_mut(),
        hbrBackground: null_mut(),
        lpszMenuName: null(),
        lpszClassName: cls_name.as_ptr(),
    };
    unsafe {
        RegisterClassW(&wc);
    }

    // First in line when Windows shuts down, so the layout is saved before other programs close
    unsafe {
        SetProcessShutdownParameters(0x4FF, 0);
    }
    let hwnd = unsafe {
        CreateWindowExW(
            WS_EX_TOOLWINDOW,
            cls_name.as_ptr(),
            cls_name.as_ptr(),
            0,
            0,
            0,
            0,
            0,
            null_mut(), // a real (never shown) window: message-only ones aren't told about shutdowns and new screens
            null_mut(),
            null_mut(),
            null(),
        )
    };
    if hwnd.is_null() {
        return;
    }

    let ipc_rx = start_pipe_server(hwnd as WinId);
    start_ready(&scripts_dir);
    let mut wm_state = WmState::new(scripts_dir);
    wm_state.failed_hotkeys = register_all(hwnd, false);
    wm_state.write_state_json(true);

    CTX.with(|cell| {
        *cell.borrow_mut() = Some(AppCtx { state: wm_state, ipc_rx: Some(ipc_rx), ticks: 0 });
    });

    unsafe {
        SetTimer(hwnd, TIMER_ID, 45, None);
    }

    let mut msg: MSG = unsafe { std::mem::zeroed() };
    while unsafe { GetMessageW(&mut msg, null_mut(), 0, 0) } > 0 {
        unsafe {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
}

#[cfg(not(windows))]
fn main() {
    println!("win11-magic-wm {} (Windows-native Rust WM core; run `cargo test` on Linux to verify layout & anti-cheat rules)", env!("CARGO_PKG_VERSION"));
}
