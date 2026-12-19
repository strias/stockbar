# stockbar

Stock prices and charts in the macOS menu bar. One Swift file, no dependencies, no account, no API key.

<p align="center"><img src="docs/screenshot.png" width="380" alt="The stockbar panel with a one-year chart open"></p>

- The menu bar shows your first ticker and its change today.
- Click it for a panel with every ticker: price, change today, change over one month.
- Click a row to open its chart. Switch between 1D, 5D, 1M, 6M, YTD, 1Y and 5Y.
- Hover over the chart to read the price at any point.
- Stocks, ETFs, mutual funds, indices, crypto and currencies: any symbol that Yahoo Finance knows.

## Install

You need macOS 14 or later, on Apple silicon or Intel.

### Download (no Xcode needed)

```bash
mkdir -p ~/Applications && cd ~/Applications
curl -fL https://github.com/strias/stockbar/releases/latest/download/stockbar-macos.zip -o stockbar.zip
unzip -o stockbar.zip && rm stockbar.zip
~/Applications/stockbar/stockbar --install
```

`--install` starts the app and makes it start at login. Keep the folder: the app runs from it, and your `config.yaml` is in it.

The binary is not notarized by Apple. A download with `curl` works as shown. If you download the zip in a browser, macOS blocks the binary; run this once to allow it:

```bash
xattr -d com.apple.quarantine ~/Applications/stockbar/stockbar
```

To remove the app: `~/Applications/stockbar/stockbar --uninstall`, then delete the folder.

### Build from source

You need Xcode (for `swiftc` and Swift Charts).

```bash
git clone https://github.com/strias/stockbar.git
cd stockbar
make install
```

To try it with no login item, use `make run`. To remove it, use `make uninstall`. `make dist` builds the release zip.

## Configure

Click **Edit config…** in the panel, or open `config.yaml` in the folder. The app reads the file again at each refresh, so there is no restart.

```yaml
# The first ticker shows in the menu bar.
tickers:
  - AAPL
  - MSFT
  - VOO

# Seconds between two refreshes (30 minimum).
refresh_seconds: 300

# Range of the chart when you open a ticker: 1d, 5d, 1mo, 6mo, ytd, 1y or 5y.
default_range: 1mo
```

If a line is wrong, the panel shows the line number and keeps the last good list.

`config.yaml` is in `.gitignore`. Your ticker list stays on your machine.

## Good to know

- **Where is the button?** On a MacBook with a notch, macOS hides menu bar items when the bar is full. stockbar asks for a place near the right side on its first start. Hold Cmd and drag the button to move it.
- **How live is the data?** The app asks for new prices every `refresh_seconds` and each time you open the panel. Prices are for the regular session. Mutual funds get one price a day.
- **Data source.** Prices come from the public chart endpoint of Yahoo Finance. It is not an official API and it can change or stop. This project is not affiliated with Yahoo.
- **Privacy.** The app sends only ticker symbols to Yahoo. It collects nothing.
- **Not financial advice.** The numbers can be late or wrong. Do not trade on them.

## Develop

Everything is in [`stockbar.swift`](stockbar.swift).

```bash
make check                              # self-checks, then live data for each ticker and range
./stockbar --snapshot out.png 1y        # draw the panel to a PNG, with no screen access
make install                            # rebuild and restart
```

The YAML reader handles only the flat form shown above. That is on purpose: it keeps the app free of dependencies.

## License

[MIT](LICENSE)
