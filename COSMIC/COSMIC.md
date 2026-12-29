# COSMIC Documentaion and Shortcuts
I already made a little report of my experience usin' KDE but I decided to try COSMIC, the desktop of PopOS!
PopOS was designed by System76 and they created their desktop (COSMIC), it's like a tilling windows with floating ones

Well, I'm gonna write the shortcuts (the goal of this file) and command

1. How to activate COSMIC on Nix:
```nix
services.desktopManager.cosmic.enable = true;
```
To avoid problems, enable de Wayland for enable:
```nix
services.displayManager.sddm = 
{
 enable = true;
 wayland.enable = true;
} ;
```
2. Then, go to COSMIC Settings > Input devices > View and customize shortcuts
, in this section you can customize the shortcuts of the default apps like the COSMIC Terminal
To create custom shortcuts with your apps, go to same way
COSMIC Settings > Input devices > View and customize shortcuts > Custom
In there, there's a button "Add shortcut" write the name and the command
I notice that it asks you for the key, and command on CLI

3. Shortcuts
Apps:
- Kitty: Super + K
- Yazi: Super + Shift + Y
- COSMIC Terminal: Super + Shift + K
- Brave: Super + B 
- App searcher: Super
- btop: Super + Shift + T


Windows:
- Maximize window: Super + M
- Minimize window: Super + Shift + M
- Move window: Super + Shift + Arrow
- Close window: Super + Shift + Q
- Swap window: Super + X 
- Focus window: Super + Arrow

Workspaces
- Workspace number X: Super + Number
Example: Workspace 1 = Super + 1

4. **Performance**: 

*CPU*: 6.8% - 7.8%
*GPU*: 6.0% - 8.0%
*RAM*: 1.29 GB

### Opinion
Between COSMIC and KDE, I think COSMIC is a little better, 'cause it has the window tilling naturally
It only uses 1.29 GB of RAM

5. **Sync only shortcuts to other machines**:
The shortcuts live in `~/.config/cosmic/com.system76.CosmicSettings.Shortcuts/v1/custom` (RON format).
This folder bundles that file in `config/` plus `cosmic-shortcuts-sync.sh`, which never touches
themes, panels or any other COSMIC config:
```bash
# Update the bundled shortcuts from this machine
./cosmic-shortcuts-sync.sh export

# Apply the bundled shortcuts on this machine (backs up the old file)
./cosmic-shortcuts-sync.sh apply --yes

# Apply directly to another machine over SSH
./cosmic-shortcuts-sync.sh apply --remote user@host --yes

# Preview without changing anything
./cosmic-shortcuts-sync.sh apply --dry-run
```
