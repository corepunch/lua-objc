# Lua Studio product requirements

- Studio supports portrait and landscape on both devices. Verify both window shapes and live preview rotation.
- Use native iOS presentations and actions. Destructive confirmation is a system
  alert with native Cancel and Delete actions. Settings uses a native navigation
  bar with the system Done item. Do not build replacement dialog button rows.
- Desktop verification reads `STUDIO_REVIEW_GITHUB_TOKEN` from the environment.
  Never retrieve the review token with the `security` CLI or trigger Keychain dialogs.
- Fastlane API authentication reads `APP_STORE_CONNECT_API_KEY_*` from ENV only.
  Local credentials live in `~/.config/lua-objc/fastlane.env` (0600), loaded by
  `.zshenv` and the ignored `fastlane/.env` link. Never log or commit their values.
