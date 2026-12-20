### Deploy a bundled app to a physical iPad or iPhone

First pair and trust the device with the Mac, unlock it, and inspect available
devices:

```sh
make list-devices
```

Deploy an app to an iPad:

```sh
make ipad-deploy APP=adventure-arena
```

The target builds for `iphoneos`, finds exactly one available physical iPad,
signs the app with a matching installed Apple Development certificate and
provisioning profile, then installs and launches it. If multiple iPads are
available, select one by name or identifier:

```sh
make ipad-deploy APP=adventure-arena IPAD_DEVICE="iPad device name or identifier"
```

If automatic signing selection cannot find a matching profile, install a
development profile that includes the target device and app identifier, or
pass its path and, if needed, the Apple Developer team ID:

```sh
make ipad-deploy APP=adventure-arena \
  IPAD_DEVICE="iPad device name or identifier" \
  PROFILE="/path/to/development.mobileprovision" TEAM="TEAMID1234"
```

Deploy to a physical iPhone with the matching target:

```sh
make iphone-deploy APP=adventure-arena
```

It expects exactly one available physical iPhone; use `make list-devices` if
selection or pairing fails. `make ipad` only builds the device app bundle;
`make ipad-deploy` performs signing, installation, and launch.
