# Conduit Notifications

The notifications of the last 24 hours in the [Omarchy](https://omarchy.org) bar, in the Conduit Dot design. Omarchy shows a notification once; this lets you read it again.

<p align="center"><img src="docs/list.png" alt="The Notifications popup: a system alert that needs attention first, then today's and yesterday's notifications stacked by app, with search, Do not disturb and clear buttons at the top" width="380"></p>

## Features
- A bell in the bar: outline when nothing is new, filled with a dot when something is unread, crossed out while Do not disturb is on.
- System alerts come first, then today and yesterday. Two or more notifications from one app, or one website, share a stack.
- Every sender has a mark: a drawing for chat, mail, calendar and other common kinds, else its first letter.
- Click a notification to go to the window that sent it. If there is none, the app opens, or the website in the browser that sent it. Long messages open in place.
- Search, clear one, a stack or all, and undo until the popup closes.
- Do not disturb: the bell button at the top of the popup, or a right click on the bell in the bar.
- Keys: Up, Down, Enter (go to the app, or open the stack), Right and Left (show all, show less), `x` or Delete (clear), `u` undo, `/` search, Esc.
- English and Indonesian.

## Requirements
Omarchy 4.6 with its own notification service.

## Install
```
omarchy plugin add https://github.com/andriar/omarchy-conduit-notifications
omarchy bar put io.github.andriar.conduit-notifications
```

## Using it
Left click opens the list. From a keybinding: `omarchy-shell io.github.andriar.conduit-notifications toggle`.

## Limits
- Omarchy keeps 24 hours and at most 100 notifications, without pictures. So does this list.
- Some system messages are never saved by Omarchy, for example most of those sent while Do not disturb is on.
- Notifications with a verification code are saved without the code.

## Security and privacy
The widget only reads Omarchy's files in `~/.local/state/omarchy/notifications`. Clearing hides a notification from this list; Omarchy's file keeps it until it ages out. What you cleared and when you last looked is kept in `~/.local/state/omarchy-conduit/notifications.json`, as keys and times without any text. A command stored in a notification is never run, message text is always drawn as plain text, and there are no network requests.

## Contributing
Run `scripts/check.sh`. The `Conduit*.qml` files and `Glyphs.js` are a pinned copy of the shared kit; update them with `scripts/sync-ui.sh`.

## License
MIT
