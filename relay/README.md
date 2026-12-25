# Online relay

Lets the Claude app on the iPhone use Phone MCP. Claude calls this service, which passes the message through
Firebase Realtime Database to the phone. It runs only while Claude is asking something.

Replace `PROJECT`, and use the database address and public web key of the same Firebase project.

## 1. Check the database rules first

In the Firebase console, open **Realtime Database > Rules**. If the top level already allows `.read` or `.write` for
other users, stop: that would let them read the phone's messages, whatever is added below it.
Otherwise add this next to the existing entries, and keep the rest as it is:

```json
"phoneMcp": {
  ".read": "auth != null && auth.token.phone_mcp === true",
  ".write": "auth != null && auth.token.phone_mcp === true"
}
```

## 2. Create the service's own account

```
gcloud iam service-accounts create phone-mcp-relay --project PROJECT
gcloud projects add-iam-policy-binding PROJECT --member serviceAccount:phone-mcp-relay@PROJECT.iam.gserviceaccount.com --role roles/firebasedatabase.admin
gcloud iam service-accounts add-iam-policy-binding phone-mcp-relay@PROJECT.iam.gserviceaccount.com --project PROJECT --member serviceAccount:phone-mcp-relay@PROJECT.iam.gserviceaccount.com --role roles/iam.serviceAccountTokenCreator
```

## 3. Deploy

`python pc/phone_mcp.py keys` prints the two `KEY_HASH` values. The keys themselves stay on the PC.

```
gcloud run deploy phone-mcp-relay --source relay --project PROJECT --region us-central1 --allow-unauthenticated --min-instances 0 --max-instances 1 --memory 512Mi --service-account phone-mcp-relay@PROJECT.iam.gserviceaccount.com --set-env-vars CLAUDE_KEY_HASH=...,PHONE_KEY_HASH=...,FIREBASE_DB_URL=...,FIREBASE_API_KEY=...,SERVICE_ACCOUNT=phone-mcp-relay@PROJECT.iam.gserviceaccount.com
```

`--allow-unauthenticated` is needed because Claude can't sign in to Google. The service checks its own key instead.

## 4. Connect

1. With the phone on the USB cable and paired: `python pc/phone_mcp.py online https://THE-SERVICE-ADDRESS`
2. On claude.ai, add a custom connector with the address it prints, choose **API key** and **Authorization: Bearer**,
   and paste the key from the clipboard. Use a personal account, because a Team shares its connectors.
3. In Phone MCP, turn on **Use from the Claude app**.
