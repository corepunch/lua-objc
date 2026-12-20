# Simulator workflows

Choose one workflow for the requested device. Reuse the current session when possible.

### Run an app in iPhone Simulator

The streaming UIKit host runs an app entry point from the Mac packager. Use
`APP` with a name from `apps/` or a repository-relative entry path:

```sh
make ios-run APP=demo/hello
make ios-run APP=adventure-arena
```

The command builds `build/ios/LuaRuntime.app` if needed, starts the packager on
port 8081, boots the configured simulator, installs the host, and launches it.
Lua, templates, and assets are served from the working tree. Keep the packager
running while the app is open for file loading and hot reload.

#### Simulator troubleshooting

- Confirm the selected Xcode and SDK with `xcode-select -p` and
  `xcrun --sdk iphonesimulator --show-sdk-version`.
- List installed simulator runtimes and devices with
  `xcrun simctl list devices available`. If Xcode Settings shows an installed
  runtime but this command reports `CoreSimulatorService connection became
  invalid` or `Connection refused`, retry `simctl` with elevated sandbox
  permissions. A restricted shell may not be allowed to connect to the host's
  CoreSimulator XPC service. That error does not mean the runtime is absent.
- `make ios-run` prefers an available iPhone 17 and can use the sole
  available iPhone simulator when that model is absent. Pass `DEVICE` with
  the name or UDID to choose a device explicitly. The command uses `simctl`
  to boot and launch even when Simulator.app is unavailable.

- If the screen says it is waiting for the packager, confirm the packager
  process is still alive and serving port 8081, then relaunch the host after
  the packager is ready.
- If an iOS build fails to link symbols for `WKWebView` or
  `WKFindConfiguration`, make sure the relevant `FRAMEWORKS` list links `WebKit`.

### Run a bundled app in iPad Simulator

Use the standalone app bundle when you want the app and its Lua files bundled
together, without the Mac packager:

```sh
make ipad-run APP=adventure-arena
```

This builds for `iphonesimulator`, bundles `apps/adventure-arena/` and the Lua
framework, then installs and launches on an available iPad simulator. Choose a
specific simulator by name or UDID with `IPAD_DEVICE`:

```sh
make ipad-run APP=adventure-arena IPAD_DEVICE="iPad Pro 13-inch (M5)"
```

If `open -a Simulator` fails but `simctl` can access CoreSimulator, build and
launch the app with an explicit simulator UDID:

```sh
make ipad-simulator APP=adventure-arena
SIMULATOR_UDID="paste-the-selected-device-udid-here"
xcrun simctl boot "$SIMULATOR_UDID" || true
xcrun simctl bootstatus "$SIMULATOR_UDID" -b
xcrun simctl install "$SIMULATOR_UDID" \
  build/ipad/iphonesimulator-arm64/adventure-arena.app
xcrun simctl launch --terminate-running-process \
  "$SIMULATOR_UDID" org.luaobjc.adventure-arena
```

Simulator builds do not need a signing profile.

### Capture and compare iOS Simulator screenshots

`simctl io screenshot` captures the active display of a booted simulator
directly. **Simulator.app does not need to be open or visible on the Mac.**
Launch the candidate app on a known device, then capture its screen:

```sh
SIMULATOR_UDID="paste-the-selected-device-udid-here"
xcrun simctl io "$SIMULATOR_UDID" screenshot /tmp/candidate.png
sips -g pixelWidth -g pixelHeight /tmp/candidate.png
```

This is how the Adventure Arena simulator image was captured: `simctl launch`
started the app on the booted iPhone 17, then
`xcrun simctl io "$SIMULATOR_UDID" screenshot /tmp/adventure-arena-simulator.png`
saved the simulator display as a PNG. The Simulator window itself was not
visible. If a restricted shell reports a CoreSimulator connection error, run
the `simctl` command with elevated sandbox permissions and retry.

For a visual comparison with a SwiftUI reference, capture both apps on the
same simulator device and iOS runtime, with matching appearance, orientation,
content, and interaction state. Put one app in the foreground and capture it,
then launch the other app on that same simulator and capture the reference.
Compare PNGs at their native pixel size; do not compare an iPhone capture with
an iPad capture or a Simulator screenshot with a macOS window screenshot.
