# Settings Window Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A Settings window that does everything `config.yaml` can do, and writes the file again on each change.

**Architecture:** A writer `configText(Config) -> String` is the inverse of `parseConfig`. A `SettingsModel` holds a `Config`, changes it, and saves it 0.6 s after the last change. A SwiftUI `SettingsView` in an `NSWindow` shows two tabs. Ticker search uses the Yahoo search endpoint.

**Tech Stack:** Swift, SwiftUI, AppKit, one file `stockbar.swift` built with `swiftc` (the existing pattern: the file has top-level code, so it stays one file).

**Spec:** `docs/superpowers/specs/2026-12-19-settings-window-design.md`

## Global Constraints

- No new dependency. macOS 14 or later.
- The window never writes over a file that has a parse error.
- The self-tests live in the `--check` branch of `stockbar.swift` as `precondition` lines; `make check` runs them.
- Search URL: `https://query1.finance.yahoo.com/v1/finance/search?q=<query>&quotesCount=8&newsCount=0`, with the `get()` helper (it sets the browser user agent).
- The written file starts with a comment that says it is written by stockbar and can be edited by hand or in Settings.

## Review Focus

1. A label with `#` (the parser cuts a line at `#`): the label must survive the round trip, or the window must not accept `#`. Decision: the writer replaces `#` with `no.`; test in Task 1.
2. A price or alert value with many digits (863237.5): `%g` writes `863238`. Decision: a shared `num(Double) -> String` writes the shortest exact form; test in Task 1. `Rule.text` uses it too, so the alert state keys stay correct.
3. Typing a label must not write the file and call Yahoo on each key: the 0.6 s save delay; test in Task 2.
4. A file with an error: the model has `error != nil`, and `save()` does nothing; test in Task 2.
5. A search query with spaces or `&`: it is percent-encoded; test in Task 3.

---

### Task 1: The YAML writer

**Files:** Modify `stockbar.swift` (after `parseConfig`, and the `--check` branch).

**Interfaces:**
- Produces: `func num(_ x: Double) -> String` (`150` for 150.0, `863237.5` for 863237.5); `func configText(_ c: Config) -> String`. `Rule.text` uses `num`.

- [ ] **Step 1: Write the failing tests in `--check`**

```swift
precondition(num(150) == "150" && num(863237.5) == "863237.5" && num(0.25) == "0.25", "num")
let full = parseConfig("tickers:\n- AAPL:\n    lines:\n      - 863237.5 a b\n    events:\n      - 2026-01-02 x\n    alerts:\n      - above 863237.5\n      - move 5%\n- VOO\nrefresh_seconds: 60\ncolumns: YTD, 1D\ndefault_range: 1y\n")
let again = parseConfig(configText(full))
precondition(again.error == nil && configText(again) == configText(full), "round trip")
precondition(again.tickers[0].lines[0].price == 863237.5 && again.refresh == 60 && again.columns == ["YTD", "1D"] && again.range == "1y", "round trip values")
var hash = Config(); hash.tickers = [Ticker(symbol: "A", lines: [Line(price: 1, label: "lot #2")])]
precondition(parseConfig(configText(hash)).tickers[0].lines[0].label == "lot no.2", "a # in a label")
precondition(configText(parseConfig(exampleConfig)) == configText(parseConfig(configText(parseConfig(exampleConfig)))), "example round trip")
```

- [ ] **Step 2: `make check`** — Expected: compile error, `num` and `configText` not found.
- [ ] **Step 3: Implement `num` and `configText`.** Ticker with no lines, events or alerts: `  - SYM`; else `  - SYM:` and the sub-lists at 6 and 8 spaces, like `exampleConfig`. Events with `dayFormat`. Keys `refresh_seconds`, `columns` (joined with `, `), `default_range`. Labels: `#` becomes `no.`, new lines become spaces.
- [ ] **Step 4: `make check`** — Expected: `self-check ok`.
- [ ] **Step 5: Commit** `Config writer: configText, the inverse of parseConfig`.

### Task 2: SettingsModel

**Files:** Modify `stockbar.swift` (after `Store`).

**Interfaces:**
- Consumes: `configText`, `loadConfig`, `configFile`, `Store.refresh()`.
- Produces: `final class SettingsModel: ObservableObject` with `@Published var config: Config`, `@Published var error: String?`, `var onSaved: () -> Void`, `func reload()`, `func changed()` (starts or restarts the 0.6 s timer), `func saveNow()` (writes atomically, then `onSaved()`; does nothing when `error != nil`), `func add(_ symbol: String)` (upper case, no duplicate, then `changed()`).

- [ ] **Step 1: Tests in `--check`** (with `STOCKBAR_CONFIG` set to a file in the temporary folder):
  - `add("orcl")` two times gives one `ORCL`.
  - `error` set: `saveNow()` leaves the file bytes the same.
  - Three `changed()` calls in 0.1 s give one write (count the `onSaved` calls after a 1 s run loop wait).
- [ ] **Step 2: `make check`** — Expected: compile error.
- [ ] **Step 3: Implement.** `reload()` sets `config` and `error` from `loadConfig()`.
- [ ] **Step 4: `make check`** — Expected: `self-check ok`.
- [ ] **Step 5: Commit** `SettingsModel: change, wait 0.6 s, write the file`.

### Task 3: Ticker search

**Files:** Modify `stockbar.swift` (after `fetch`).

**Interfaces:**
- Produces: `struct Found { let symbol, name, kind, exchange: String }`, `func parseSearch(_ data: Data) -> [Found]`, `func searchURL(_ q: String) -> URL`, `func search(_ q: String, done: @escaping ([Found]) -> Void)`.

- [ ] **Step 1: Tests in `--check`:** `searchURL("s&p 500").absoluteString` contains `q=s%26p%20500`; live: `search("oracle")` (with `wait`) contains a `Found` with symbol `ORCL`.
- [ ] **Step 2: `make check`** — Expected: compile error.
- [ ] **Step 3: Implement.** Keys `quotes[].symbol`, `shortname` (else `longname`), `quoteType`, `exchDisp`. Drop results whose symbol fails the parser's ticker check.
- [ ] **Step 4: `make check`** — Expected: `self-check ok` and the live line.
- [ ] **Step 5: Commit** `Ticker search with the Yahoo search endpoint`.

### Task 4: The window

**Files:** Modify `stockbar.swift` (views, `SettingsMenu`, `App`, the launch flags), `README.md`.

**Interfaces:**
- Consumes: `SettingsModel`, `search`, `Found`, `columnLabels`, `ranges`.
- Produces: `struct SettingsView: View`, `func showSettings()`, gear item "Settings…" (⌘,), launch flag `--settings` (opens the window at start, for the visual check).

- [ ] **Step 1: Implement.**
  - Tickers tab: search field (0.3 s delay, results under it, a click or Return adds); a `List` with `.onMove` and a − button; the selected ticker's lines (price field, label field), events (`DatePicker`, label), alerts (pop-up above / below / move, value field), each row with −, each section with +.
  - General tab: three column pop-ups (the 2nd and 3rd can be "None"; no repeats), refresh time (30 s minimum), default range pop-up.
  - Error state: the error text, an "Open file" button, all other controls disabled.
  - The window reloads the model on `NSWindow.didBecomeKeyNotification`.
  - `onSaved` calls `store.refresh()`.
- [ ] **Step 2: `make check`** — Expected: `self-check ok`.
- [ ] **Step 3: Visual check.** Run with a copy of the config (`STOCKBAR_CONFIG`) and `--settings`, capture the window, look at both tabs. Add a ticker by search, add a line, change a column; read the file: it has the changes and parses.
- [ ] **Step 4: README:** the Settings window in "Configure".
- [ ] **Step 5: Commit** `Settings window`.
