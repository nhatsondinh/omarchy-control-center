# omarchy-control-center

A compact quick-settings panel plugin for the [Omarchy](https://omarchy.org/) shell.

It adds a single bar widget (a small battery/volume/Wi-Fi status pill) that opens a grouped control panel, so you don't need separate bar buttons for audio, Bluetooth, network, brightness, and power.

## Features

- **Status pill on the bar**: battery percentage, Wi-Fi signal dots, and a volume ring around the icon (low battery is highlighted).
- **Wi-Fi page**: toggle Wi-Fi, scan, connect/disconnect, and enter a password for secured networks.
- **Bluetooth page**: toggle Bluetooth, scan, and pair/connect/disconnect devices.
- **Quick toggles**: Night Light, Do Not Disturb, Stay Awake, and Lock.
- **Sliders**: volume (with mute) and display brightness.
- **Power profile**: pick **Power saver**, **Balanced**, or **Performance**. The choice is saved separately for battery and AC power (using Omarchy's `omarchy-powerprofiles-*` commands), just like the built-in Power panel.

The panel uses live shell services (UPower, Pipewire, Networking, Bluetooth) and Omarchy's built-in UI components, so it follows the current theme.

## Install

```bash
omarchy plugin add https://github.com/nhatsondinh/omarchy-control-center.git --enable
```

Then place the widget where you want it (the installer can prompt for a bar section), or add it manually from the bar settings.

## Manual install

```bash
git clone https://github.com/nhatsondinh/omarchy-control-center.git \
  ~/.config/omarchy/plugins/io.github.nhatsondinh.control-center
omarchy plugin validate ~/.config/omarchy/plugins/io.github.nhatsondinh.control-center
omarchy plugin enable io.github.nhatsondinh.control-center --section right
```

## Usage

- **Left click** the pill to open/close the panel.
- In the panel: click **Wi-Fi** / **Bluetooth** to open their page, **right click** those tiles to toggle power directly.
- Pick a **Power profile** at the bottom of the main page.

## Notes

- Requires Omarchy (Quickshell-based shell). It relies on `omarchy-powerprofiles-list/set`, `omarchy-brightness`, `omarchy-bluetooth-*`, and other standard Omarchy commands.
- Display brightness control uses `brightnessctl`/`omarchy brightness`; it is hidden in effect on systems without a backlight.

## License

MIT
