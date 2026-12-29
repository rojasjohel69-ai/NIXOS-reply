# KDE Documentation
This is the second desktop I include on my NixOS, with Hyprland and COSMIC. I'll give you all the steps to install it and configure
(you can use the script)

1. **Enable the services**: When you turn on the service, Nix automatically install all the packages for KDE

```bash
services.desktopManager.plasma6.enable = true;
```

2. **Keybindings**: You can configure the shortcuts on the settings and Keyboard
Then, search the script Krohnite or Polonium to set a window tiling
Apps:
- Alacritty: Super + Shift + A
- Brave browser: Super + B
- ChatGPT: Super + C
- Gemini: Super + G
- btop: Super + Shift + T
- Kitty: Super + K
- Konsole: Super + Shift + K
- System Settings: Super + Shift + P
- System Monitor: Super + Shift + M
- Yazi: Ctrl + Y

Windows
- Close window: Super + Shift + Q
- Focus window: Super + X
See details on the shortcuts

4. **Performance**: Aproximations 
*CPU*: 2,0% - 7,0%
*GPU*: 2,0% - 11,3%


**NOTES**: 
- To close session on CLI:
```bash
qbus org.kde.Shutdown /Shutdown logout #Close session
dbus-run-session
```

