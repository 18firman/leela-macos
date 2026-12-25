# Leela

Lightweight macOS menu bar system monitor for tracking SSD health (TBW), real-time internet speed, monthly data usage, battery health, and core Mac performance.

Leela started as a first project for everyday use: keeping an eye on SSD endurance (TBW) as all-SSD storage becomes standard, and keeping track of internet usage—especially when working off phone tethering/hotspots.

## Why Leela?

Modern Macs rely on SSDs whose lifespan is tied to TBW (Terabytes Written), which varies by capacity and spec. Browser caches, swap activity, and heavy file work quietly add up over time.

On the tethering side, macOS doesn't give you a quick built-in view of current download/upload rates, monthly totals, and per-interface history. Leela puts those checks in the menu bar without subscriptions or bloat.

## Features

- **SSD Health & TBW (NVMe SMART):** Total Bytes Written (TBW), Data Units Written with US comma grouping, Wear / Percentage Used, and Available Spare.
- **Internet Speed & Monthly Usage:** Live download and upload rates in the menu bar and dashboard, active connection detection (Wi-Fi or LAN / Ethernet), monthly totals with proportional bars, and per-interface history stored locally in `wifi_usage.json`.
- **Dashboard Overview:** Clean grid covering CPU, RAM, Disk Free, SSD TBW, Battery & Cycle Count, Power / Adapter, and Internet, plus monthly usage history.
- **Battery & Power:** Charge percentage, charging status, Cycle Count, FCC / Design Capacity (mAh), Current Capacity, Voltage, Amperage, Adapter wattage, and estimated Battery Power (W).
- **Sensors & System Info:** Active Cores / Total Logical Cores and Uptime (no fabricated temperature readings when sensors aren't exposed).
- **UI & Ergonomics:** Liquid Glass styling with System / Light / Dark toggle, 3.0s polling interval, US comma grouping for large numbers, and an About tab with dynamic device context, copyable local data folder path, and Instagram `@firmanmawlana`.

## Requirements

- macOS 14 (Sonoma) or later
- Apple Silicon Mac (M1 / M2 / M3 / M4) — tested on MacBook Pro M1 Pro
- Optional: `smartmontools` (`smartctl`) via Homebrew for full NVMe SMART reporting

## Install & Run

### Release Bundle
1. Download `Leela-macOS.zip` from Releases.
2. Extract it and move `Leela.app` to `Applications`.
3. Launch `Leela.app` — it runs from the menu bar near the top-right of your screen.

### Build from Source
Clone the repository, enter the directory, and run:

    swift build -c release
    mkdir -p "Leela.app/Contents/MacOS"
    cp .build/release/FMStatsApp "Leela.app/Contents/MacOS/Leela"
    chmod +x "Leela.app/Contents/MacOS/Leela"
    open "Leela.app"

## Privacy & Local Storage

All data stays local under `~/Library/Application Support/Leela/`. Nothing is uploaded to external servers.

## Contact

Firman Maulana — Instagram: https://www.instagram.com/firmanmawlana/

## License

MIT License.
