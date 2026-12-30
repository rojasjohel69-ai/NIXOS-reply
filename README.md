# NIXOS-reply
This repositorie is a documentation of how to install and configure the desktops COSMIC, KDE and set up Hyprland. The goal is to have a backup of my dotifles and let the users copy my workflow of window tilling if they want to
1. You can use the script in each folder, they only overwrite the keybindings.
2. You can see the keybindings of each folder to copy them
   You can copy my dotfiles and reply it on other machines

## Summarize 
**Hyprland**: To set up Hyprland on Nix, follow this summarized steps:
1. Install the package on the configuration file:
   ```bash
   # Nano is already installed on NixOS
   sudo nano /etc/nixos/configuration.nix
   ```
   You'll open the file, go to the packages section
   ```nix
   packages = with pkgs; [
    ...
    hyprland
    ...
    ];
    ```
2. Then, enable the service
   ```nix
   programs.hyprland.enable = true;
   #Enable the SDDM service with wayland
   services.displayManager.sddm = 
   {
    enable = true;
    wayland.enable = true;
   } ;
   ```
   **KDE and COSMIC**: They're similar to enable and easy. You only have to enable their services on the config file
   To install KDE, write:
   ```nix
   services.desktopManager.plasma6.enable = true;
   ```
   To install COSMIC:
   ```nix
   services.desktopManager.cosmic.enable = true;
   ```
   Nix will automatically install all the neccesary dependencies

   ### How to copy the config
   To copy the config in yours(make a backup):
   ```bash
   #Copy the repo
   git clone https://github/rojasjohel69-ai/NIXOS-reply
   #Copy the config
   sudo cp ~/NIXOS/configuration-nix-backup.txt /etc/nixos/configuration.nix
   ```
If you don't want to use the script, use these command
KDE:
```bash
cp ~/NIXOS/KDE/shortcuts-kde.txt ~/.config/kglobalshortcutsrc
```
COSMIC:
```bash
cp ~/NIXOS/COSMIC/config/.config/cosmic/com.system76.CosmicSettings.Shortcuts/v1/custom ~/.config/cosmic/com.system76.CosmicSettings.Shortcuts/v1/custom
```
