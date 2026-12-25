# iPhone apps

- **Phone MCP** lets Claude Code on a PC use an iPhone's features. Each one has its own switch in the app.
- **Test App** is a tap counter and a 10-second reminder, used to try out the build.

## Build

Every push to `main` builds both apps on a GitHub Mac and checks Phone MCP in a simulator.
Open the repo's **Actions** tab, open the latest run, and download **PhoneMCP-ipa** under Artifacts.
Unzip it to get `PhoneMCP.ipa`.

## Install over USB from Windows

1. Install iTunes from Apple's website and Apple Mobile Device Support.
2. Connect the iPhone, unlock it, and tap **Trust**.
3. Open [iloader](https://github.com/nab138/iloader), sign in, and import `PhoneMCP.ipa`.
4. On the iPhone, trust your Apple ID in **Settings > General > VPN & Device Management**, and turn on
   **Settings > Privacy & Security > Developer Mode**.

With a free Apple ID an app stops opening after 7 days. Install it again to renew it.

## Connect Claude Code

1. Keep the USB cable connected and open Phone MCP on the iPhone.
2. Tap **Pair a computer**, run `python pc/phone_mcp.py pair`, and tap **Allow** if the codes match.
3. Add the server to Claude Code, using the full path:
   `claude mcp add --scope user phone -- python C:\path\to\pc\phone_mcp.py`
4. Turn on what Claude may use.

`python pc/phone_mcp.py status` shows whether the phone is connected.

## Use it from the Claude app on the phone

This needs a small online service, because Claude can't reach an app on the same phone directly.
See [relay/README.md](relay/README.md).

## Safety

- Every switch is off at first. Claude can't see the tools of a switch that is off.
- **Ask me first** needs a tap on the phone before changes, deletions, camera, microphone, clipboard reading and links.
- Only the USB cable works unless **Also allow Wi-Fi** or **Use from the Claude app** is on. Wi-Fi traffic is not encrypted.
- The PC's access key is in `.phone-mcp.json` in your user folder. **Disconnect all computers** makes it useless.
- **Activity** in the app lists everything Claude asked for.
