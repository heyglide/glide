# Privacy and data

Glide runs on your Mac and sends your data only to the AI provider you configure. It has no Glide server, no account and no telemetry. It also contacts GitHub to check for updates.

## What leaves your Mac

| Data | Sent to | When |
|---|---|---|
| A screenshot of the current screen (at most 960 px wide, JPEG) | Your configured provider | Only while a task you started is running |
| Your request, and text summaries of up to 8 earlier tasks | Your configured provider | With each model call |
| Saved facts from `memory.json` (about 300 tokens at most) | Your configured provider | In the system prompt of each task |
| An update check, with the app version and your IP address but nothing about you or your tasks | GitHub | Every 2 hours. Turn it off in **Settings → About** |

Glide never captures the screen in the background. Its own windows are left out of every screenshot.

## What stays on your Mac

- **API keys and sign-ins** are kept in the login Keychain (service `app.glide.keys`). The UI shows only a masked hint, or your ChatGPT account's email. Signing out of ChatGPT also revokes the session at OpenAI.
- **Settings and usage counters** are in `~/Library/Application Support/Glide/settings.json`.
- **Saved facts** are in `~/Library/Application Support/Glide/memory.json`. You can view, edit and delete them in **Settings → Personalize**. Glide refuses to save anything that looks like a password, code, key or card number.
- **Speech recognition** runs on device whenever the selected language supports it.
- **Spoken replies** use the system voices on this Mac.
- **Logs** at `~/Library/Logs/Glide/core.log` record timings and errors only. They never contain request bodies, screenshots or keys.

Screenshots are held in memory only and are never written to disk.

## Staying in control

- Moving the mouse or typing pauses Glide until you stop.
- Pressing **Esc** twice stops a task at once.
- Before an action that sends, posts, buys or deletes, Glide shows what it is about to do and waits for **Allow**.
- **New Session** (in the menu bar menu or the panel) forgets earlier tasks. The session also resets after 15 minutes of inactivity.

## Removing all data

```bash
rm -rf ~/Library/Application\ Support/Glide ~/Library/Logs/Glide
```

Then open **Keychain Access**, search for `app.glide.keys`, and delete those items.
