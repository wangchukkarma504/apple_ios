# Online relay

Lets the Claude app on the iPhone use Phone MCP. It is a Cloudflare Worker on the free plan: the phone keeps a
connection open to it, and Claude's requests go through that connection. When a free limit is reached, requests fail
until the next day instead of costing money.

It stores only the list of switched-on tools. What Claude asks and what the phone answers is passed on, not kept.

## Put it online

`python pc/phone_mcp.py keys` prints the two values below. They are fingerprints; the keys themselves stay on the PC.

```
cd relay
npx wrangler@4 login
npx wrangler@4 deploy --var CLAUDE_KEY_HASH:... --var PHONE_KEY_HASH:...
```

It prints the relay's address, `https://phone-mcp-relay.NAME.workers.dev`. To remove it: `npx wrangler@4 delete`.

## Connect

1. With the phone on the USB cable and paired: `python pc/phone_mcp.py online https://THE-ADDRESS`
2. On claude.ai, add a custom connector with the address it prints, choose **API key** and **Authorization: Bearer**,
   and paste the key from the clipboard. Use a personal account, because a Team shares its connectors.
3. In Phone MCP, turn on **Use from the Claude app**.

## Test

`node --test tests/relay.test.mjs`. The GitHub build also runs it together with the app in a simulator.
