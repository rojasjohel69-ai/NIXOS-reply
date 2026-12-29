# Documentation of Hyprland

To complete the desktops I have on my NixOS, I decided write about my config of Hyprland and dependencies I use on it. Like the others, I'll explain this 
step by step and explaining what I did

1. **Use a TTY**:
- I installed NixOS with my USB on the web (get the USB here: https://nixos.org/download/ ), with no desktop to install Hyprland
go to the configuration on:

```bash
sudo nvim /etc/nixos/configuration.nix
# You can use the editor you want (Vim, Neovim, Nano, ...)
```
Write these lines to enable Hyprland:

```nix
programs.hyprland.enable = true;

#Activate SDDM if you have it

services.displayManager.sddm = 
{
 enable = true;
 wayland.enable = true;
} ;

#Packages:
packages = with pkgs; [
 #...
 hyprland
 #...
];

#Run the last command
start-hyprland
```
- I decided to put the bar vertically in the left usin'. At first, Noctalia doesn't have the config file by default
```bash
mkdir -p ~/.config/noctalia/config.toml
nano ~/.config/noctalia/config.tml
```
Write this
```toml
[bar.left]
position = "left"
thickness = 48
start = ["launcher"]
```

2. **Performance**: 
To check the CPU and the RAM, I installed Noctalia 

```lua
hl.on("hyprland.start", function()
 hl.exec_cmd("noctalia --daemon")
end)
```

|  CPU   |  GPU   |  RAM   | 
| :----  | :----  | :----- |
| 4%-13% | 5%-10% | 1.3 GB |

The computer doesn't have any problems, 'cause the combination Hyprland + Noctalia is an entire desktop by itself
- These are my computer info:
OS: NixOS 26.11 (Zokor)
Kernel: Linux 6.8.71
CPU: AMD A6-9225 RADEON R4
GPU: AMD Radeon R4 Graphics

3. **Shortcuts**: 
This is my favorite part, here's a brief version of the keybindings (more details on the config fie)
- Super + C: ChatGPT
- Super + W: WhatsApp
- Super + G: Gemini
- Super + K: Kitty
- Super + Shift + Arrow: Move/switch windows
- Super + L: Floating window
- Super + X: Focus a window

4. **Sync Hyprland config to other machines**:
My config is `~/.config/hypr/hyprland.lua` (Lua). This folder bundles it in `config/`
plus `hyprland-config-sync.sh` (export/apply with backups, local or over SSH):
```bash
# Update the bundled config from this machine
./hyprland-config-sync.sh export

# Apply the bundled config on this machine (backs up the old file)
./hyprland-config-sync.sh apply --yes

# Apply directly to another machine over SSH
./hyprland-config-sync.sh apply --remote user@host --yes

# Preview without changing anything
./hyprland-config-sync.sh apply --dry-run
```
After applying, run `hyprctl reload` (or restart Hyprland).

