Put your own installers here before you build the stick. Setup installs them automatically
at first sign-in (after the built-in apps).

  .msi                    installed silently
  .msix / .appx           installed for you
  .exe                    installed silently if it's an Inno Setup, NSIS, InstallShield or WiX
                          installer (most are). For anything else, make a text file with the
                          same name ending in .args holding its silent switches, e.g.
                              MyApp-Setup.exe
                              MyApp-Setup.args      containing:  /quiet /norestart
                          Without one, its installer simply opens for you to click through.
  winget.txt              one winget ID per line (e.g. Mozilla.Firefox) to install from winget

Each file's digital signature is checked and shown in the log; unsigned ones are still
installed (you chose them) but listed in SETUP-PROBLEMS.txt so you know.
Only add installers you trust and got from the official site.
