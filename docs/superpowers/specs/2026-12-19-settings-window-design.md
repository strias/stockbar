# Settings window

Date: 2026-12-19. Status: proposed.

## Why

stockbar is public. People who do not know YAML cannot add tickers, lines, events or
alerts. A settings window gives them everything the file can do.

## Goals

- A window that does everything `config.yaml` can do: tickers (find, add, remove, put in
  order), and for each ticker its lines, events and alerts; the columns, the refresh time and
  the default chart range.
- A search bar that finds tickers by name or symbol.
- The YAML file stays. A person who likes the file can still edit it by hand.

## Non-goals

- Sync between Macs. A new file format. New config features that the file cannot hold.

## Anti-goals

- The window must never destroy a config. If the file has an error, the window does not write
  over it.

## Approaches

- **A. The window writes the whole YAML file again (chosen by Santiago).** A clean file with a
  short header comment. Hand edits still work. Personal comments go.
- B. The window changes only the lines it must change, so comments stay. Rejected: a much bigger
  YAML reader and writer, and it can break on rare layouts.
- C. The data lives in the app (UserDefaults or JSON), and the file is only for import and
  export. Rejected: nearly the same as A, but a second format and an import step.

## Design

- **Open it:** a new item "Settings…" (⌘,) in the gear menu. "Edit config file…" stays for
  people who like the file.
- **Window:** one normal window, SwiftUI in an `NSWindow`, with two tabs.
  - **Tickers:** on the left, the list of tickers, with drag to put them in order and a − button.
    Above it, the search field. On the right, the selected ticker: its lines (price, label), its
    events (date, label) and its alerts (above / below / move, value), each with + and −.
  - **General:** the columns (1 to 3, in order, from 1D, 5D, 1M, 3M, 6M, YTD, 1Y), the refresh
    time, the default chart range.
- **Search:** the Yahoo search endpoint
  (`query1.finance.yahoo.com/v1/finance/search?q=…&quotesCount=8&newsCount=0`), 300 ms after the
  last key. Each result shows symbol, name, type and exchange. A click or Return adds the ticker.
  Tested on 2026-12-19: it works with no key.
- **Save:** each change writes the file at once (atomic write) and the panel reloads. There is no
  Save button. The file starts with a comment: written by stockbar, edit it by hand or in
  Settings.
- **Writer:** one function `configText(Config) -> String`. The `--check` self-test reads the
  example and a full config, writes them, and reads them again: the result must be the same.
- **File with an error:** the window shows the error with its line number and an "Open file"
  button, and all its controls are off until the file is correct.
- **Hand edit while the window is open:** the window reads the file again when it comes to the
  front.

## Left to the builder

- The exact layout, sizes and words of the window.
- How the user picks a column order (for example three pop-up menus).
