<p align="center"><img src="docs/icon.png" width="128" alt=""></p>

# VeoStocks

Your stocks at a glance, in the menu bar of your Mac: prices, charts, your own buy and sell lines, and alerts. Free, with no account.

**[Download VeoStocks for macOS](https://github.com/strias/veostocks/releases/latest/download/veostocks.dmg)** · macOS 14 or later · [santiagotrias.com/veostocks](https://santiagotrias.com/veostocks/)

VeoStocks was named **stockbar** before version 1.6.0. It is the same app: [how to update](#install).

⭐ If you like it, a star helps other people find it.

☕ VeoStocks is free. If it helps you, [buy me a coffee on Ko-fi](https://ko-fi.com/santiagotrias) (no account needed) or [sponsor it on GitHub](https://github.com/sponsors/strias).

<p align="center"><img src="docs/menubar.png" width="520" alt="VeoStocks in the macOS menu bar, with its panel open: a six-month chart of AAPL with a sell line, a buy line and a dated event"></p>

<p align="center"><a href="https://santiagotrias.com/veostocks/">Watch the 23-second video</a></p>

- The menu bar shows your first ticker and its change today, or another ticker that you pick, or the gain today of your holdings.
- Click it for a panel with every ticker, a small chart of its day (the dashed line is the close before), its price and up to three change columns (1D, 1M and 6M by default; set them with `columns:`).
- Click a row to open its chart. Switch between 1D, 5D, 1M, 6M, YTD, 1Y and 5Y. Hover to read the price at any point.
- See pre-market and after-hours prices. Outside the regular hours, a small line under the price shows the last trade (a sunrise for pre-market, a moon for after hours). The 1D chart shows those hours in gray.
- Add your own price lines and dated events to each chart, each in one of five colors. Dividends (blue) and splits (yellow) show automatically. A future event shows above the chart until its day comes.
- Enter the shares you own and what you paid. The panel shows the value, the gain today and the total gain of each position and of all of them, and draws your cost on the chart. The eye button hides the amounts and keeps the percentages.
- Change everything in a Settings window, with a ticker search. No need to edit a file.
- Get a macOS notification when a price crosses a level, or when a stock moves a lot in one day. The bell on a price line in Settings notifies you when the price crosses that line.
- Stocks, ETFs, mutual funds, indices, crypto and currencies: any symbol that Yahoo Finance knows. If your list has prices in more than one currency, each row shows its currency.
- Read the three latest headlines under an open chart. Point at one for a card with its picture, full title and a short summary; a click opens the article in your browser. Turn them off with `news: off`.
- When a newer version is out, the panel and the gear menu show **Get version …**.

## Install

You need macOS 14 or later, on Apple silicon or Intel.

1. Download **veostocks.dmg** from the [latest release](https://github.com/strias/veostocks/releases/latest).
2. Open it and drag **VeoStocks** to **Applications**.
3. Open VeoStocks from Applications. It shows in the menu bar, not in the Dock.
4. Allow notifications when macOS asks, if you want alerts.
5. In the gear menu at the top right of the panel, tick **Open at login**.

Or install it with Homebrew (if Homebrew refuses, run `brew trust strias/tap` first):

```bash
brew install --cask strias/tap/veostocks
```

**Coming from stockbar (before 1.6.0)?** Install VeoStocks the same way and open it. It copies your settings, closes stockbar, and offers to move the old app to the Trash. Open at login stays on if it was on.

To remove it: untick **Open at login** in the gear menu, quit it, and delete the app. Your settings are in `~/Library/Application Support/veostocks/`.

## Configure

Open the gear menu in the panel and click **Settings…** (⌘,). There you can find and add tickers, drag them into order, and give each one price lines, events and alerts. The General tab has the columns, the refresh time and the default chart range. Each change saves at once.

<p align="center"><img src="docs/settings.png" width="560" alt="The Settings window with the ticker list and the price lines, events and alerts of AAPL"></p>

The settings live in a plain file, `~/Library/Application Support/veostocks/config.yaml`. To edit it by hand, click **Edit config file…** in the gear menu. The app reads it again about two seconds after you save it, so there is no restart and no refresh to click. The Settings window writes the whole file again, so comments you add by hand go. If the file has an error, the window shows it and changes nothing until you correct it.

```yaml
tickers:
  - AAPL
  - NVDA:
      holdings:         # what you own: shares, then the cost of one share; one line for each purchase
        - 40 at 95.50
      lines:            # a dashed line on the chart: price, a label, then a color if you want one
        - 120 buy below (green)   # yellow, red, green, blue or purple; none is yellow
        - 200 sell above (red) (alert)   # (alert) at the end: notify when the price crosses this line, up or down
      events:           # a marker on the chart: date, a label, then a color if you want one
        - 2025-06-10 bought (green)   # orange, red, green, purple or pink; none is orange
      alerts:           # a macOS notification
        - above 250     # the price crosses 250 upward
        - below 100
        - move 5%       # the change today is 5% or more, up or down
  - VOO

# Seconds between two refreshes (30 minimum).
refresh_seconds: 300

# The change columns of each row, 1 to 3, in this order. Any of 1D, 5D, 1M, 3M, 6M, YTD, 1Y.
columns: 1D, 1M, 6M

# Range of the chart when you open a ticker: 1d, 5d, 1mo, 6mo, ytd, 1y or 5y.
default_range: 1mo

# The menu bar shows: ticker (the first ticker and its change today), a ticker of your list like NVDA, or holdings (the gain today of your holdings).
menu_bar: ticker

# Three headlines under an open chart: on or off.
news: on
```

- Holdings have one total for each currency: the app does not convert currencies. The gain today is against the close before. With `menu_bar: holdings`, the menu bar shows the gain today of the first currency.
- A line that is far from the prices of the chart shows as text above the chart, so the chart does not go flat.
- The chips under the chart hide or show the dividends and your own marks. The Dividends chip shows only when the range has a dividend.
- A price alert notifies when the price crosses its value. If the price is already past the value when you add the alert, it waits for the next cross. It can notify again after the price crosses back. A `move` alert notifies at most once a day. A ticker with alerts has a bell next to its name, and the menu bar shows a bell until you open the panel.
- If a line in the file is wrong, the panel shows the line number and keeps the last good list.

## Good to know

- **Where is the button?** On a MacBook with a notch, macOS hides menu bar items when the bar is full. VeoStocks asks for a place near the right side on its first start. Hold Cmd and drag the button to move it.
- **How live is the data?** The app asks for new prices every `refresh_seconds` and each time you open the panel. The price and the change columns are for the regular session; pre-market and after-hours trades show apart, on US exchanges that have them. Mutual funds get one price a day. Alerts can be as late as `refresh_seconds`.
- **Old numbers.** If Yahoo does not answer for a ticker, its row keeps the last numbers. After two missed refreshes the row goes dim, and so does the menu bar title when it shows that ticker.
- **The change today** is against the close before, the same as Yahoo Finance.
- **Many tickers.** The app spreads its calls to Yahoo. If Yahoo refuses because of too many calls, the app stops its refreshes for 1 minute, then 2, 4 and up to 60. When the list is higher than the screen, the rows scroll.
- **Data source.** Prices, dividends and headlines come from public endpoints of Yahoo Finance. The headlines for crypto, mutual funds and some exchanges have no pictures. It is not an official API and it can change or stop. This project is not affiliated with Yahoo.
- **Privacy.** The app sends Yahoo your ticker symbols and the text you type in the ticker search, and nothing else. When you open a chart, it loads the pictures of the headlines from the addresses that Yahoo gives, which can be servers of a publisher; `news: off` stops that. One time a day it asks GitHub for the number of the latest version; it sends nothing about you. It collects nothing. Your holdings, lines, events and alerts stay on your Mac. [Privacy details](https://santiagotrias.com/veostocks/#privacy).
- **Alerts need the Mac awake.** VeoStocks checks at each refresh. After sleep it checks at the next refresh, so an alert can be late but it is not lost.
- **Not financial advice.** The numbers can be late or wrong. Do not trade on them.

## Develop

One Swift file, no dependencies: everything is in [`veostocks.swift`](veostocks.swift). You need Xcode for `swiftc` and Swift Charts.

```bash
make            # build VeoStocks.app
make check      # self-checks, with no network
make check-live # the same, then live data from Yahoo for your tickers and each range
make install    # open at login, and start it
make dist       # dist/veostocks.dmg and dist/veostocks-macos.zip, for Apple silicon and Intel
VEOSTOCKS_CONFIG=/tmp/test.yaml VeoStocks.app/Contents/MacOS/VeoStocks --snapshot out.png 1y   # draw the panel to a PNG
```

The YAML reader handles only the form shown above. That is on purpose: it keeps the app free of dependencies.

To check a download: each release lists the SHA-256 of its files, and has them in `SHA256SUMS`. Put that file next to the download and run `shasum -a 256 -c SHA256SUMS`; the file must say OK.

To install with Terminal (a `curl` download is not blocked):

```bash
cd /Applications
curl -fL https://github.com/strias/veostocks/releases/latest/download/veostocks-macos.zip -o veostocks.zip
unzip -oq veostocks.zip && rm veostocks.zip
open VeoStocks.app
```

To report a bug or send a change, see [CONTRIBUTING.md](CONTRIBUTING.md).

## Contact

Santiago Trias · [santiagotrias.com/veostocks](https://santiagotrias.com/veostocks/) · veostocks@santiagotrias.com

## License

[MIT](LICENSE)
