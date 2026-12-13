# Battery Bar

Battery Bar is a macOS menu bar app for the battery in this Mac. Click the icon for charge, health, temperature, power, and energy mode. History shows recent charge sessions. If Battery Health 3 is installed, its past readings are imported on first launch.

Right-click the icon for Launch at Login and Quit. Changing Low Power, Automatic, or High Power asks for an administrator password.

<!-- Optional: add a screenshot of the menu bar icon and panel. -->

## Requirements

- macOS 14 or later
- Swift 6

## Build

```sh
./build.sh
```

That writes an ad-hoc signed `BatteryBar.app` in the repository root.

## Run and install

Try it from the build directory:

```sh
open BatteryBar.app
```

To install it, copy that app to `/Applications` and open it from there. Turn on Launch at Login only after the app is in Applications, because the login item follows the copy that is running.

## Forks

Change `CFBundleIdentifier` in `Resources/Info.plist` before you ship your own build. Launch at Login is registered for that bundle id.
