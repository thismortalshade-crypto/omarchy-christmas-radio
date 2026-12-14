# Christmas Radio

A bar widget and holiday-themed radio player for the Omarchy shell, featuring a Santa hat bar icon, a clickable colorized Christmas wreath with twinkling lights and a **"Stations"** bow, curated Christmas streams, and live Radio Browser search.

![Christmas Radio preview](preview.png)

## Features

- **Santa hat bar icon:** Matches your active Omarchy bar theme when idle and lights up in festive crimson and white while playing. Left-click opens the player, right-click toggles play/pause, and middle-click mutes/unmutes.
- **Holiday player panel:** Displays a large full-color pine & holly wreath with a golden musical note in the center, twinkling fairy lights (respecting `omarchy toggle animations`), live song-title metadata, transport controls, and a volume slider.
- **Clickable "Stations" wreath:** Click the wreath (or press `S` / `Enter`) to browse 11 curated HTTPS Christmas streams (SomaFM, Christmas FM, 181.FM, 0N Radio) and search hundreds more live via the public [Radio Browser API](https://www.radio-browser.info/).
- **Keyboard friendly:** `Space` toggles play/pause, `←` / `→` switches stations, `M` mutes, `S` / `Enter` opens search, `Esc` returns to the player or closes the panel, and `Tab` moves between bar panels.
- **Shell-native & safe:** Uses qualified `qs.Commons`, `Text.PlainText` rendering for all untrusted stream/directory text, bounded HTTPS requests, owner-only `$XDG_RUNTIME_DIR` IPC sockets, and `i18n/en.json` translations. No background processes or timers run when idle.

## Dependencies

- `mpv` — audio stream playback via local IPC socket
- `curl` — live HTTPS station search against `de1.api.radio-browser.info` (only queried when opening or typing in station search; curated stations work even without directory search)
- `python3` — sends short JSON commands to `mpv`'s local Unix socket

All three are included in a standard Omarchy installation. No elevated privileges or background services are required.

## Install

```bash
omarchy plugin add https://github.com/thismortalshade-crypto/omarchy-christmas-radio --enable
```

To place it in a specific bar section:

```bash
omarchy bar put io.github.thismortalshade-crypto.christmas-radio --section right
```

## Configuration

Optional per-plugin settings can be configured in `~/.config/omarchy/shell.json` under `io.github.thismortalshade-crypto.christmas-radio`:

| Setting | Type | Default | Description |
| --- | --- | --- | --- |
| `volume` | integer (`0`–`100`) | `75` | Initial playback volume percentage. |

## Update

```bash
omarchy plugin update io.github.thismortalshade-crypto.christmas-radio
```

## Remove

```bash
omarchy plugin remove io.github.thismortalshade-crypto.christmas-radio
```

## License

MIT — see [LICENSE](LICENSE).
