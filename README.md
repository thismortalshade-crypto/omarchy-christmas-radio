# Christmas Radio

A bar widget and holiday-themed radio player for the Omarchy shell, featuring a Santa hat bar icon, a clickable colorized Christmas wreath with twinkling lights and a **"Stations"** bow, curated Christmas streams, and live Radio Browser search.

![Christmas Radio preview](preview.png)

## Features

- **Santa hat bar icon:** Matches your active Omarchy bar theme when idle and lights up in festive crimson and white while playing. Left-click opens the player, right-click toggles play/pause, and middle-click mutes/unmutes.
- **Holiday player panel:** Displays a large full-color pine & holly wreath with a golden musical note in the center, twinkling fairy lights (respecting `omarchy toggle animations`), live song-title metadata, transport controls, automatic reconnection (up to 3 attempts if a stream drops), and a volume slider.
- **Clickable "Stations" wreath:** Click the wreath (or press `S` / `Enter`) to browse 11 curated HTTPS Christmas streams (SomaFM, Christmas FM, 181.FM, 0N Radio) and search hundreds more live via the public [Radio Browser API](https://www.radio-browser.info/).
- **Keyboard friendly:** `Space` toggles play/pause, `←` / `→` switches stations, `M` mutes, `S` / `Enter` opens search, `Esc` returns to the player or closes the panel, and `Tab` moves between bar panels.
- **Shell-native & safe:** Uses qualified `qs.Commons`, `Text.PlainText` rendering for all untrusted stream/directory text, bounded HTTPS requests, a public-IP-enforced stream bridge (`stream_bridge.py`) that blocks loopback, private, link-local, and non-global destinations at connection time and across every redirect/playlist hop, a single owner-only `$XDG_RUNTIME_DIR` IPC socket cleaned up on exit, and `i18n/en.json` translations. No background processes or timers run when idle.

## Dependencies

- `mpv` — audio decoding and playback via local IPC socket (fed validated audio bytes on stdin with `--access-references=no`, `--autoload-files=no`, `--load-scripts=no`, `--ytdl=no`, and `--demuxer=lavf` restricted to `pipe,fd`)
- `curl` — live HTTPS station search against `de1.api.radio-browser.info` (only queried when opening or typing in station search; curated stations work even without directory search)
- `python3` — runs `stream_bridge.py` (stdlib-only public-IP stream validation, ICY metadata extraction, and single-socket lifecycle) and sends short JSON IPC commands to `mpv`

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
