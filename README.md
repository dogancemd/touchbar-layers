# TouchBar Layers

English · [Русский](README.ru.md)

### Your ChatGPT Codex, Claude, and Antigravity limits, live on your MacBook's Touch Bar.

Finally a good use for the Touch Bar: see how much of your Codex, Claude, and Antigravity subscription is left and when it resets, at a glance, without opening a single settings page.
Hold <kbd>Fn</kbd> to flip to a few more handy layers: a status strip, an app dock, or the stock macOS controls.

Free and open source. No paid tools, no Keychain access, no tokens touched.

![TouchBar Layers on a MacBook Pro: Codex and Claude limits on the Touch Bar](docs/screens/touchbar-photo-wide.jpg)

---

## Why

If you live in Codex and Claude Code, the question you ask most often is *"how much do I have left, and when does it reset?"* The answer is buried in settings pages. TouchBar Layers puts it on the one screen that is always visible and otherwise mostly idle.

## The main layer: AI limits

![Close-up of the AI layer on the Touch Bar](docs/screens/touchbar-photo-close.jpg)

![AI layer screenshot](docs/screens/ai.png)

- **Every window** each provider reports: Claude 5‑hour and weekly, Codex weekly (and 5‑hour on plans that have it), and Antigravity Gemini 5‑hour and weekly (swipe sideways when all three don't fit at once).
- **Percent left**, never "used", with a bar and the time until the window resets.
- **Colour by state** and a **stale marker** when data is old, so the numbers never lie.
- Tap a logo to open ChatGPT, Claude, or Antigravity; long‑press a tile to refresh now.

## More layers

| Fn button | What the Touch Bar shows |
|---|---|
| 🤖 **AI** | Remaining Codex, Claude, and Antigravity limits per window (scrollable strip): percent **left**, a bar, time until reset, colour by state |
| 📊 **Status** | Crypto and currency rates of your choice (BTC and EUR/USD by default) · VPN state, free disk space, battery (only when unplugged) · outside temperature, weather icon, clock |
| ⚙️ **System Controls** | The stock macOS Control Strip (brightness, volume, media) |
| 📱 **Native** | The stock buttons of the frontmost app |
| 📅 **Apps** | Large app icons, tap to launch |
| 🌀 **Fidget** | A fidget spinner, seen from the side, in the left third: swipe one finger to spin it, touch and hold to stop it |

![Status layer](docs/screens/status.png)
![Apps layer](docs/screens/apps.png)

### Keyboard shortcut

Hold <kbd>⌘</kbd> and <kbd>L</kbd>, then press a layer number. Numbers follow the order of the layers in `profiles.json`; with the default layout:

| Shortcut | Layer |
|---|---|
| <kbd>⌘</kbd> <kbd>L</kbd> <kbd>1</kbd> | AI |
| <kbd>⌘</kbd> <kbd>L</kbd> <kbd>2</kbd> | Status |
| <kbd>⌘</kbd> <kbd>L</kbd> <kbd>3</kbd> | System Controls |
| <kbd>⌘</kbd> <kbd>L</kbd> <kbd>4</kbd> | Native |
| <kbd>⌘</kbd> <kbd>L</kbd> <kbd>5</kbd> | Apps |
| <kbd>⌘</kbd> <kbd>L</kbd> <kbd>6</kbd> | Fidget |

The shortcut needs **Accessibility** access: System Settings → Privacy & Security → Accessibility → turn on TouchBar Layers. Without it everything else works as before. <kbd>⌘</kbd> <kbd>L</kbd> still reaches the app in front (in a browser it focuses the address bar); only the number pressed while <kbd>L</kbd> is held is intercepted. The app watches key presses only to recognise this shortcut, and stores or sends none of them.

### Two-finger swipe

Swipe two fingers left on the Touch Bar for the next layer, right for the previous one. It steps through the layers the app draws (AI, Status, Apps, Fidget with the default layout) and skips System Controls and Native, since those hand the Touch Bar back to macOS and no swipe could bring you back from them. The Touch Bar senses only sideways movement, so there is no up/down swipe. One finger still taps and scrolls as before, and spins the Fidget spinner.

### The AI tile, decoded

```
 [logo]  5h  83% ━━━━━━━░░  3h 20m     7d  80% ━━━━━━━░░  2d 14h
          │    │    │          └ time until this window resets
          │    │    └ remaining share of the window
          │    └ percent left (never "used")
          └ window length, taken from the provider
```

| Colour | Remaining |
|---|---|
| 🟢 green | > 60 % |
| 🟡 yellow | 30–60 % |
| 🟠 orange | 10–30 % |
| 🔴 red | < 10 % |
| ⚪ grey + `~` | data is stale; the last known value is kept |

If there has never been any data the tile says `N/A`. It never pretends you have 100 %.

## Requirements

- MacBook Pro with a Touch Bar and Apple Silicon (the build targets arm64), macOS 15 (developed and tested on 15.8 / M1).
- Command Line Tools for Xcode (`xcode-select --install`): they provide `/usr/bin/python3`, and `swiftc` when you build from source.
- Node.js 18+ (from nodejs.org, Homebrew, or anywhere on your `PATH`; or set `TBL_NODE=/path/to/node`).
- For Codex limits: the ChatGPT desktop app or the `codex` CLI, signed in.
- For Claude limits: the Claude desktop app (it ships Claude Code) and a one‑time sign‑in to Claude Code in Terminal.
- For Antigravity limits: the `agy` CLI (`~/.local/bin/agy`, Homebrew, or on `PATH`; or set `TBL_AGY_BIN`), signed in via `agy login`.

## Install

**From the latest release** (prebuilt app, no Swift build):

```bash
cd ~/Downloads
curl -fLO https://github.com/Genesius001/touchbar-layers/releases/latest/download/touchbar-layers.zip
unzip -oq touchbar-layers.zip && cd touchbar-layers && ./scripts/install.sh
```

The prebuilt app is ad‑hoc signed but not notarized by Apple. Downloading with `curl` as above works as is; if you download the zip in a browser instead, macOS may refuse to start the app, so use the commands above or build from source.

**From source:**

```bash
git clone https://github.com/Genesius001/touchbar-layers.git
cd touchbar-layers
./scripts/install.sh
```

Then, once:

1. **Enable the Fn buttons.** System Settings → General → Login Items & Extensions → Extensions → Quick Actions → **Touch Bar**, tick the five buttons. macOS does not allow apps to do this for you.
   The installer registers the buttons itself, but macOS still requires this one manual tick for buttons it has not seen before. If a button is missing from the Fn menu, this is the place to check.
2. **Set up Claude Code** (only for Claude limits). In Terminal run

   ```bash
   cd ~/Library/Application\ Support/touchbar-layers/probe && ~/.local/bin/claude
   ```

   sign in with your Claude subscription if asked, answer **Yes, I trust this folder** (it is an empty folder used only for the limit checks), then type `/exit`. TouchBar Layers never answers that prompt for you. Claude Code reports limits only for Claude Pro / Max subscriptions, and only after its first reply, so the Claude tile shows `N/A` until the first background check completes.
3. **Allow location** when macOS asks (only for local weather). Coordinates are rounded to 0.1° (about 11 km), saved locally, and sent in that rounded form to Open‑Meteo to fetch the forecast. Setting `"location": {"auto": false}` turns off location detection; the coordinates of the city you set in `settings.json` are then sent instead. To send nothing at all, remove the temperature and weather tiles from the Status layer.

4. **Allow Accessibility** when macOS asks (only for the [keyboard shortcut](#keyboard-shortcut)).

Running `install.sh` again updates everything in place. It keeps your own `profiles.json` and `settings.json` and your Fn checkboxes (as long as the button titles stay the same). Use `./scripts/install.sh --reset-profiles` to go back to the default layout.

## Uninstall

```bash
./scripts/uninstall.sh --dry-run   # show what would be removed
./scripts/uninstall.sh             # remove everything
```

Rollback restores your original Touch Bar and Fn settings (saved on first install), removes only the Fn buttons this project created (tracked in `quick-actions.json`), background agents, the app, its settings, cache and logs, the Claude Code status line hook and the `claude` shim. It does not touch Node.js, your Claude Code sign‑in, or the location and Accessibility permissions (System Settings → Privacy & Security).

## How it works

```
                 ┌──────────────── Fn menu (Quick Actions) ───────────────┐
                 │  🤖 AI   📊 Status   ⚙️ System   📱 Native   📅 Apps  │
                 └───────────────────────┬────────────────────────────────┘
                                         │ tbl-switch.sh <id> → state.json + Darwin notification
                                         ▼
   ai-quota.mjs (Node, every 5 min) ──► ~/Library/Caches/touchbar-layers/*.json ──► TouchBarLayers.app (Swift)
     • Codex: codex app-server                    ▲                                  draws the layer with the
     • Antigravity: agy usage --json              │                                  private Touch Bar API
     • BTC / FX / weather                         │
   claude-probe.py (every 10 min) ──► Claude Code ─┘ status line → rate_limits only
```

- **Profile switching.** Each layer is an Automator Quick Action shown in the Fn menu. It writes the active profile to `state.json` and posts a Darwin notification; the app redraws instantly. System Controls and Native switch the stock Touch Bar presentation mode instead of drawing anything.
- **Codex.** `ai-quota.mjs` talks to the local `codex app-server` over JSON‑RPC (`account/rateLimits/read`). The account id in the response is discarded.
- **Antigravity.** `ai-quota.mjs` runs `agy usage --json` and keeps the Gemini Models 5‑hour and weekly remaining percentages and reset times. No tokens or credentials are read, and no model request is spent.
- **Claude.** Claude Code passes `rate_limits` (5‑hour and 7‑day, percent used and reset time) to its status line command. Every 10 minutes `claude-probe.py` opens Claude Code in a pseudo‑terminal, asks the smallest model for a one‑letter reply, and the status line script saves **only** those numbers. No tokens are read, stored or refreshed.
- **Status data.** Crypto prices from Coinbase, exchange rates from open.er-api.com, stock prices from Yahoo Finance, weather from Open‑Meteo. All free, no API keys. Only the pairs that appear as tiles in your layout are requested.
- **No flicker.** Tiles update in place; during a refresh the previous values stay until new ones arrive.

### Customize your layers

Your own copies live in `~/Library/Application Support/touchbar-layers/`. Updates never overwrite them (`install.sh --reset-profiles` restores the defaults). After editing, switch to another layer and back with <kbd>Fn</kbd> to apply; new market tiles get their first value within five minutes.

**`profiles.json`** lists the layers and the tiles on each. Tile types: `quota`, `appIcon`, `value`, `clock`, `vpn`, `disk`, `battery`, `weatherIcon`, `flexibleSpace`, `scroll`, `group`, `spinner`, `text`. Every tile can have `onTap` and `onLongPress` actions (`launchApp`, `openURL`, `refreshQuota`, `switchProfile`).

Rates and prices are `value` tiles. Put any pair in `source`:

```json
{ "type": "value", "label": "ETH",     "source": "crypto:ETH",  "format": "usd"  },
{ "type": "value", "label": "EUR/USD", "source": "fx:EUR/USD",  "format": "rate" },
{ "type": "value", "label": "USD/JPY", "source": "fx:USD/JPY",  "format": "rate" },
{ "type": "value", "label": "NVDA",    "source": "stock:NVDA",  "format": "usd"  }
```

- `crypto:<SYMBOL>` is the USD price of any coin Coinbase lists, `fx:<BASE>/<QUOTE>` any pair of ISO currency codes, `stock:<TICKER>` the last price of a US-listed stock in dollars (from Yahoo Finance's public chart endpoint, which is unofficial and may change).
- `format`: `usd` shows `$48.5K`, `rate` shows `1.09`, `temp` shows `30°C` or `86°F`, following your region settings. The clock follows the system 12/24-hour format.
- Add apps to the Apps layer with `{ "type": "appIcon", "app": "/Applications/Slack.app", "width": 64, "onTap": { "action": "launchApp", "app": "/Applications/Slack.app" } }`. Apps that are not installed are skipped.
- `scroll` holds other tiles in `items` in a strip of fixed `width` (330 points, about a third of the Touch Bar, if left out). Swipe it sideways when they don't fit; it wraps around, so it never reaches an end. Add `"wrap": false` to stop at both ends instead (the AI layer does this):

  ```json
  { "type": "scroll", "width": 330, "items": [
    { "type": "value", "label": "BTC",     "source": "crypto:BTC", "format": "usd"  },
    { "type": "value", "label": "CHF/USD", "source": "fx:CHF/USD", "format": "rate" },
    { "type": "value", "label": "CHF/TRY", "source": "fx:CHF/TRY", "format": "rate" }
  ] }
  ```
- `group` puts tiles from `items` side by side in a cell of fixed `width`, with `"align"` set to `left`, `center` or `right`. Give the right side of a layout the same width as a `scroll` on the left and the tiles between them stay centred.
- `spinner` is a fidget spinner seen from the side, as wide as its `width` (330 points if left out). Swipe one finger across it to spin it; touch and hold to stop it. `"color": "R,G,B"` sets the body colour.
- `flexibleSpace` pushes the tiles around it apart, which is how the Status layer gets its left, centre and right groups.

**`settings.json`** controls weather: `"location": {"auto": true}` to follow your Mac's location, or `"auto": false` with a fixed `"weather": {"name": "Berlin", "lat": 52.52, "lon": 13.41}`.

## Privacy and costs, honestly

- **Keychain is never touched.** Earlier designs read the Claude OAuth token; this project deliberately does not.
- **Claude checks use your subscription.** Every check is a real one‑letter request to the smallest model, about 144 a day, which costs a tiny part of your Claude limit. Change `StartInterval` in `com.touchbarlayers.claude-probe.plist` to check less often, or remove that agent to turn Claude checks off.
- **Only official endpoints and local CLIs** for Codex, Claude, and Antigravity.
- **Weather needs a location.** With automatic location on (the default), your coordinates rounded to 0.1° are sent to Open‑Meteo; with it off, the coordinates of the city in `settings.json` are sent. Remove the weather tiles to send none. Market data requests (Coinbase, open.er-api.com, Yahoo Finance) contain no personal data.
- **Claude checks run only when the status line is ours.** If your Claude Code already has its own status line, the installer leaves it alone and does not start the background checks, so no limit is spent for nothing.
- Caches are written with mode `0600` and contain only percentages, reset times and public prices.

## Caveats

- **Private API.** Custom layers use Apple's private `DFRFoundation` framework (the same approach as MTMR and Pock). It works on macOS 15 but may break in a future release. No SIP changes, no code injection.
- **Fn button order** is decided by macOS (it sorts by title) and cannot be set by the app.
- **Quick Action latency.** macOS takes about a second to run a Quick Action, so very fast consecutive switches can be dropped.
- **Ad‑hoc signing.** The app is built locally and signed ad hoc. After a rebuild macOS may ask for the location permission again, and Accessibility access may need to be removed and added again for the keyboard shortcut.

## Development

```bash
~/.local/node/bin/node --test test/*.test.mjs   # unit tests for the data layer (Node 18+)
./scripts/build-app.sh                       # build the Swift app into build/
~/.local/node/bin/node ai-quota.mjs --once   # one collection pass, prints a summary
```

Project layout:

```
app/Sources/        Swift app: private Touch Bar wrapper, layers, tiles
ai-quota.mjs        collector daemon (Codex, Antigravity, Claude status line file, market data, weather)
lib/                pure functions, covered by tests
scripts/            install, uninstall, Quick Action generator, Claude probe and status line
config/             default profiles and settings
```

## Contributing

Issues and pull requests are welcome, especially new tile types, other AI providers, English translations of comments and messages, and testing on other Touch Bar Macs.

## License

[MIT](LICENSE)

*Not affiliated with Apple, OpenAI, Anthropic, or Google. ChatGPT, Codex, Claude, Antigravity, and Touch Bar are trademarks of their respective owners.*
