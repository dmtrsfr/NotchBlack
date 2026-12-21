<img src="docs/icon.png" width="128" alt="NotchBlack app icon">

# NotchBlack: hide the MacBook notch on macOS 27

**A free, open-source TopNotch alternative for macOS 27 Golden Gate.** NotchBlack turns the menu bar black so the notch disappears into the bezel, and can hide app menus and menu bar icons until you hover.

It also works as a lightweight replacement for menu bar managers like Bartender, Ice and Thaw, many of which stopped working when macOS 27 changed how the menu bar is drawn.

Follow me on X for more stuff: [@dimasiefier](https://x.com/dimasiefier)

![NotchBlack on macOS 27: a black menu bar hiding the MacBook notch, with app menus and icons that appear on hover](docs/demo.gif)

## Features

- **Black menu bar.** The notch blends into a solid black strip across the top of the screen.
- **Works with your wallpaper.** Your own pictures and Apple's built-in wallpapers, including Golden Gate, Tahoe, Sonoma and the dynamic ones. See [Wallpapers](#wallpapers).
- **Rounded corners.** Black rounded corners just below the menu bar, in Small, Medium or Large.
- **Hide App Menus.** Covers File, Edit, View and the rest of the app menus while keeping the Apple logo and the app name visible. Hover the menu bar to the left of the notch and they fade back in.
- **Hide Menu Bar Icons.** Covers the status icons to the right of the notch, keeping only Control Center and the clock. Hover to the right of the notch to show them. This can replace a menu bar manager like Bartender, Ice or Thaw.
- **Launch at Login**, from the app's own menu.

Every overlay lets clicks through, so menus and icons still work while they're hidden. Keyboard shortcuts and Ctrl+F2 are unaffected.

## Requirements

- A MacBook with a notch
- Apple silicon
- Tested on macOS 27 (Golden Gate). It should also work on macOS 13 and later, but older versions haven't been tested.
- Apple's command line tools, to build it. If you don't have them, run `xcode-select --install` once.

## Install

```sh
git clone https://github.com/dmtrsfr/NotchBlack.git
cd NotchBlack
./install.sh
```

This builds the app, copies it to `/Applications` and opens it. A new icon appears in the menu bar, and the menu bar turns black within a couple of seconds.

To update, run `git pull && ./install.sh`.

Building it yourself means there's no unsigned download for Gatekeeper to block.

## Usage

Click the menu bar icon to open the menu:

| Item | What it does |
| --- | --- |
| Hide Notch | Turns the black menu bar on or off. Turning it off removes the black strip. |
| Round Corners | Off, Small, Medium or Large |
| Hide App Menus | Hides the app menus until you hover left of the notch |
| Hide Menu Bar Icons | Hides status icons, except Control Center and the clock, until you hover right of the notch |
| Launch at Login | Starts NotchBlack automatically. The app must be in `/Applications`. |
| Hide This Icon After 30 Seconds | Removes NotchBlack's own icon from the menu bar 30 seconds after launch or after you close its menu. The app keeps running. Open NotchBlack again from Applications or Spotlight to bring the icon back. |
| Accessibility | Shows whether Accessibility access is on. Click it to fix. |
| Allow wallpaper capture… *(only with a live wallpaper)* | Appears if you choose a live wallpaper, such as Sequoia, but declined Screen Recording access. Click it to grant access. |

### Accessibility permission

Hide App Menus and Hide Menu Bar Icons use Accessibility to find exactly where the menus, Control Center and the clock are. Without it, they fall back to estimating these positions.

Grant it in **System Settings → Privacy & Security → Accessibility**.

Because each local build has a new signature, macOS may forget the permission after you rebuild. If the strips start landing in slightly the wrong place, remove NotchBlack from the list with **–** and add it again.

### Screen Recording permission

NotchBlack asks for Screen Recording only when you choose a live wallpaper, such as Sequoia or Macintosh. macOS draws these on the fly and keeps no picture of them, so the app takes one snapshot of the wallpaper window. It never captures other windows, and the snapshot stays on your Mac.

If you don't grant it, everything else works and the live wallpaper stays as it is, without the black strip. To grant it later, click **Allow wallpaper capture…** in the menu, or go to **System Settings → Privacy & Security → Screen & System Audio Recording**.

## Wallpapers

While Hide Notch is on, the wallpaper becomes a still picture with the black strip. In Automatic mode, the picture follows light and dark appearance.

| Wallpaper | Works | Notes |
| --- | --- | --- |
| Your own pictures and photos | Yes | |
| Golden Gate, Tahoe, Sonoma | Yes | |
| Dynamic wallpapers (Grid, Chroma, Big Sur, Ventura Graphic and others) | Yes | If macOS is still downloading the wallpaper, the strip appears once the download finishes |
| Sequoia, Macintosh and other live wallpapers | With Screen Recording | Without it, the wallpaper stays as it is |
| Shuffle | No | The wallpaper is left as it is |

After you change the wallpaper, macOS shows it first. For a second or two the menu bar looks like standard macOS, without the black strip, rounded corners or hidden menus and icons. Then they all appear together.

To get an Apple wallpaper's animation back, turn off Hide Notch and choose the wallpaper again in System Settings.

## How it works

- **Black bar.** Like TopNotch, NotchBlack saves a copy of your wallpaper with a black strip the height of the menu bar, and sets that copy as your desktop picture. macOS then draws the menu bar on black and switches its text to white. To find the picture, the app reads which wallpaper is selected for each display and desktop in macOS's wallpaper settings. If it can't tell which wallpaper is selected, it leaves the desktop alone.
- **Corners and strips.** These are small borderless windows just above the menu bar's window level. They ignore mouse clicks, appear on every desktop, and hide themselves in full-screen apps. They only appear once the black strip is in place.

## Known limitations

- **Wallpapers become still.** Animated and dynamic wallpapers stop moving while Hide Notch is on. See [Wallpapers](#wallpapers).
- **A short delay after you change the wallpaper.** The black strip appears a second or two after the new wallpaper.
- **Brief notch on the lock screen.** The notch shows briefly on the lock screen and the login screen, because apps can't draw there.
- **Screen recorders may hide the app name.** If a recorder excludes itself from the recording while it owns the menu bar, its name and menus disappear from the video. For example, Recordly does this when "Hide HUD from recordings" is on. Click into the app you're recording after you start.

## FAQ

### How do I hide the notch on macOS 27?

Install NotchBlack and turn on **Hide Notch** from its menu bar icon. The menu bar turns solid black, so the notch on a MacBook Pro or MacBook Air blends into it. macOS 27 has no built-in setting for this.

### Is there a TopNotch alternative for macOS 27?

Yes, NotchBlack. It uses the same black-wallpaper-strip approach as TopNotch, with rounded corners, and it's built and tested on macOS 27 Golden Gate. It also adds hiding app menus and menu bar icons.

### Bartender, Ice or Thaw stopped working on macOS 27. Can NotchBlack replace them?

For the most common use, yes. macOS 27 draws the whole menu bar as one window, which broke many menu bar managers. **Hide Menu Bar Icons** doesn't move or rearrange icons. It covers them with a black strip and reveals them when you hover to the right of the notch, so it isn't affected by that change. Control Center and the clock always stay visible.

You can't choose individual icons to keep visible or reorder them. If you need that, a full menu bar manager is still the better fit.

### Can I hide the app menus (File, Edit, View) but keep the app name?

Yes, turn on **Hide App Menus**. The Apple logo and the active app's name stay visible. Everything up to the notch is hidden until you hover there.

### Does it work with my own wallpaper?

Yes. Choose any picture or Apple wallpaper in System Settings, and NotchBlack updates within a couple of seconds. Live wallpapers like Sequoia need Screen Recording access. See [Wallpapers](#wallpapers).

### Is it free? Does it collect data?

It's free and open source under the MIT license. It has no network access, analytics or accounts. All it does is draw on your screen. Wallpaper snapshots stay on your Mac.

### Does it work on macOS 26 Tahoe, Sequoia or Sonoma?

It's built for macOS 27 and should run on macOS 13 and later, but older versions haven't been tested. If you try it, please open an issue saying how it went.

## Uninstall

1. Turn off Hide Notch to remove the black strip. For an Apple wallpaper, choose it again in System Settings to get its animation back. Then choose **Quit NotchBlack** from the menu.
2. Delete `/Applications/NotchBlack.app`.
3. Optionally, remove its data:

   ```sh
   rm -rf ~/Library/Application\ Support/NotchBlack
   defaults delete local.notchblack
   ```

## License

[MIT](LICENSE)

NotchBlack is not affiliated with TopNotch or Apple.
