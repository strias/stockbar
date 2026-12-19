<p align="center"><img src="docs/icon.png" width="128" alt=""></p>

# stockbar

Stock prices and charts in the macOS menu bar. One Swift file, no dependencies, no account, no API key.

<p align="center"><img src="docs/screenshot.png" width="380" alt="The stockbar panel with a one-year chart open"></p>

- The menu bar shows your first ticker and its change today.
- Click it for a panel with every ticker, a small chart of its day (the dashed line is the close before), its price and up to three change columns (1D, 1M and 6M by default; set them with `columns:`).
- Click a row to open its chart. Switch between 1D, 5D, 1M, 6M, YTD, 1Y and 5Y. Hover to read the price at any point.
- Add your own price lines and dated events to each chart, each in one of five colors. Dividends (blue) and splits (yellow) show automatically. A future event shows above the chart until its day comes.
- Change everything in a Settings window, with a ticker search. No need to edit a file.
- Get a macOS notification when a price crosses a level, or when a stock moves a lot in one day.
- Stocks, ETFs, mutual funds, indices, crypto and currencies: any symbol that Yahoo Finance knows.

## Install

You need macOS 14 or later, on Apple silicon or Intel.

1. Download **stockbar.dmg** from the [latest release](https://github.com/strias/stockbar/releases/latest).
2. Open it and drag **stockbar** to **Applications**.
3. Open stockbar from Applications. The app is signed and notarized by Apple, so macOS opens it after one "downloaded from the internet" question.
4. Allow notifications when macOS asks, if you want alerts.
5. In the gear menu at the top right of the panel, tick **Open at login**.

To check a download: each release lists the SHA-256 of its files, and has them in `SHA256SUMS`. Put that file next to the download and run `shasum -a 256 -c SHA256SUMS`; the file must say OK.

With Terminal instead (a `curl` download is not blocked):

```bash
cd /Applications
curl -fL https://github.com/strias/stockbar/releases/latest/download/stockbar-macos.zip -o stockbar.zip
unzip -oq stockbar.zip && rm stockbar.zip
open stockbar.app
```

To remove it: untick **Open at login** in the gear menu, quit it, and delete the app. Your settings are in `~/Library/Application Support/stockbar/`.

## Configure

Open the gear menu in the panel and click **Settings…** (⌘,). There you can find and add tickers, drag them into order, and give each one price lines, events and alerts. The General tab has the columns, the refresh time and the default chart range. Each change saves at once.

<p align="center"><img src="docs/settings.png" width="560" alt="The Settings window with the ticker list and the price lines, events and alerts of AAPL"></p>

The settings live in a plain file, `~/Library/Application Support/stockbar/config.yaml`. To edit it by hand, click **Edit config file…** in the gear menu. The app reads it again at each refresh, so there is no restart. The Settings window writes the whole file again, so comments you add by hand go. If the file has an error, the window shows it and changes nothing until you correct it.

```yaml
# The first ticker shows in the menu bar.
tickers:
  - AAPL
  - NVDA:
      lines:            # a dashed line on the chart: price, a label, then a color if you want one
        - 120 buy below (green)   # yellow, red, green, blue or purple; none is yellow
      events:           # a marker on the chart: date, a label, then a color if you want one
        - 2025-06-10 bought (green)   # orange, red, green, purple or pink; none is orange
      alerts:           # a macOS notification
        - above 200     # the price crosses 200 upward
        - below 100
        - move 5%       # the change today is 5% or more, up or down
  - VOO

# Seconds between two refreshes (30 minimum).
refresh_seconds: 300

# The change columns of each row, 1 to 3, in this order. Any of 1D, 5D, 1M, 3M, 6M, YTD, 1Y.
columns: 1D, 1M, 6M

# Range of the chart when you open a ticker: 1d, 5d, 1mo, 6mo, ytd, 1y or 5y.
default_range: 1mo
```

- A line that is far from the prices of the chart shows as text above the chart, so the chart does not go flat.
- The chips under the chart hide or show the dividends and your own marks. The Dividends chip shows only when the range has a dividend.
- A price alert notifies when the price crosses its value. If the price is already past the value when you add the alert, it waits for the next cross. It can notify again after the price crosses back. A `move` alert notifies at most once a day. A ticker with alerts has a bell next to its name, and the menu bar shows a bell until you open the panel.
- If a line in the file is wrong, the panel shows the line number and keeps the last good list.

## Good to know

- **Where is the button?** On a MacBook with a notch, macOS hides menu bar items when the bar is full. stockbar asks for a place near the right side on its first start. Hold Cmd and drag the button to move it.
- **How live is the data?** The app asks for new prices every `refresh_seconds` and each time you open the panel. Prices are for the regular session. Mutual funds get one price a day. Alerts can be as late as `refresh_seconds`.
- **Data source.** Prices and dividends come from the public chart endpoint of Yahoo Finance. It is not an official API and it can change or stop. This project is not affiliated with Yahoo.
- **Privacy.** The app sends only ticker symbols to Yahoo. It collects nothing. Your lines, events and alerts stay in your config file.
- **Not financial advice.** The numbers can be late or wrong. Do not trade on them.

## Develop

Everything is in [`stockbar.swift`](stockbar.swift). You need Xcode for `swiftc` and Swift Charts.

```bash
make            # build stockbar.app
make check      # self-checks, then live data for each ticker and range
make install    # open at login, and start it
make dist       # dist/stockbar.dmg and dist/stockbar-macos.zip, for Apple silicon and Intel
STOCKBAR_CONFIG=/tmp/test.yaml stockbar.app/Contents/MacOS/stockbar --snapshot out.png 1y   # draw the panel to a PNG
```

The YAML reader handles only the form shown above. That is on purpose: it keeps the app free of dependencies.

To report a bug or send a change, see [CONTRIBUTING.md](CONTRIBUTING.md).

## Contact

Santiago Trias · [santiagotrias.com/stockbar](https://santiagotrias.com/stockbar/) · stockbar@santiagotrias.com

## License

[MIT](LICENSE)
