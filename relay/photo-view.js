// Shows a photo in the chat (MCP Apps). Without this, Claude keeps pictures from tools in a closed box.
// The page has no network access: it only draws the picture that Claude hands to it.

export const PHOTO_VIEW = {
  uri: "ui://phone-mcp/photo",
  name: "Photo from the iPhone",
  mimeType: "text/html;profile=mcp-app",
};

export const PHOTO_PAGE = `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Photo from the iPhone</title>
<style>
  html, body { margin: 0; background: transparent; overflow: hidden; }
  img { display: block; max-width: 100%; max-height: 440px; margin: 0 auto; border-radius: 12px; }
  p { margin: 0; padding: 12px; font: 15px/1.4 system-ui, sans-serif; color: var(--color-text-secondary, #808080); }
  [hidden] { display: none; }
</style>
</head>
<body>
<p id="note">Waiting for the iPhone</p>
<img id="photo" alt="Photo from the iPhone" hidden>
<script>
  const note = document.getElementById("note");
  const photo = document.getElementById("photo");
  const send = (message) => parent.postMessage({ jsonrpc: "2.0", ...message }, "*");
  const resize = () => send({
    method: "ui/notifications/size-changed",
    params: { width: document.documentElement.clientWidth, height: Math.max(44, Math.ceil(document.body.getBoundingClientRect().height)) },
  });
  const say = (text) => {
    note.textContent = text;
    note.hidden = false;
    photo.hidden = true;
  };
  const show = (result) => {
    const parts = Array.isArray(result?.content) ? result.content : [];
    const picture = parts.find((part) => part.type === "image" && /^image\\/(jpeg|png)$/.test(part.mimeType));
    if (!picture) return say(parts.find((part) => part.type === "text")?.text ?? "The photo did not arrive.");
    photo.onload = () => {
      note.hidden = true;
      photo.hidden = false;
    };
    photo.onerror = () => say("The photo could not be shown.");
    photo.src = "data:" + picture.mimeType + ";base64," + picture.data;
  };

  addEventListener("message", ({ source, data }) => {
    if (source !== parent || data?.jsonrpc !== "2.0") return;
    if (!data.method) {
      if (data.id === 1) send({ method: "ui/notifications/initialized", params: {} });
      return resize();
    }
    if (data.method === "ui/notifications/tool-result") show(data.params);
    if (data.method === "ui/notifications/tool-cancelled") say("Cancelled.");
    if (data.id !== undefined) send({ id: data.id, result: {} }); // ping, and the goodbye before the page is removed
  });
  new ResizeObserver(resize).observe(document.body);
  send({
    id: 1,
    method: "ui/initialize",
    params: {
      protocolVersion: "2026-01-26",
      appInfo: { name: "phone-mcp-photo", version: "1.0" },
      appCapabilities: { availableDisplayModes: ["inline"] },
    },
  });
</script>
</body>
</html>`;
