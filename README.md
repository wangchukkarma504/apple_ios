# Test App

A small iPhone app: a tap counter and a 10-second reminder notification.

## Build

Every push to `main` builds the app on a GitHub Mac. To get the file, open the repo's
**Actions** tab, open the latest run, and download **TestApp-ipa** under Artifacts.
Unzip it to get `TestApp.ipa`.

## Install over USB from Windows

1. Install iTunes from Apple's website, not the Microsoft Store.
2. Connect the iPhone, unlock it, and tap **Trust**.
3. Hold **Shift**, click the AltServer tray icon, choose **Sideload .ipa**, pick the iPhone, and select `TestApp.ipa`.
4. On the iPhone, trust your Apple ID in **Settings > General > VPN & Device Management**.
5. Turn on **Settings > Privacy & Security > Developer Mode** and restart when asked.

With a free Apple ID the app stops opening after 7 days. Install it again to renew it.
