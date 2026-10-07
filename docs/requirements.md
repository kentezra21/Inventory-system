# Minimum requirements

These are sizing estimates from the stack (Flutter apps, a Go API, PostgreSQL in Docker), not benchmarks on real
shop hardware. Treat the "recommended" column as the target for a smooth experience.

## Till or office PC (POS or Inventory app on Windows)

| | Minimum | Recommended |
|---|---|---|
| OS | Windows 10 64-bit (version 1809 or later) | Windows 11 |
| CPU | 64-bit dual core, 2 GHz (Celeron J4125 class) | Core i3 / Ryzen 3, 4 cores |
| Memory | 4 GB | 8 GB |
| Storage | 1 GB free | SSD with 5 GB free |
| Screen | 1366 × 768 | 1920 × 1080 (the dashboard uses two columns from 900 px) |
| Network | Wi-Fi or LAN to the shop server; the POS keeps selling offline | wired LAN for the till |
| Scanner | any USB barcode scanner in keyboard mode (HID) | — |
| Receipt printer | optional: any ESC/POS thermal printer, 58 or 80 mm, by USB or LAN | 80 mm with auto-cutter and a cash drawer port, on LAN |

The apps also run in Chrome or Edge (current versions) on the same hardware.

## Phones and tablets

| | Minimum |
|---|---|
| Android | 8.0 or later, 2 GB RAM, a rear camera with autofocus for scanning |
| Receipt printer (Android) | optional: a Bluetooth or LAN ESC/POS thermal printer, or a handheld with a built-in printer |
| iPhone / iPad | iOS 13 or later |

## Shop server (API and database)

The shop's server can be one of the shop's PCs or a small separate machine. It must stay on during trading hours: the
console shows it as down otherwise.

| Option | Minimum |
|---|---|
| Separate mini-PC or VPS (Linux, Docker) | 2 CPU cores, 2 GB RAM (4 GB recommended), 20 GB SSD, Ubuntu 24.04 |
| On the till or office PC (Windows installer, no Docker; see [installation.md](installation.md)) | Windows 10 (1809) or 11, 64-bit, 2 cores, **4 GB RAM**, 5 GB free disk (SSD recommended) |
| On the office PC with Docker Desktop (development) | Windows 10/11 64-bit with virtualisation and WSL 2, 4 cores, **8 GB RAM**, 20 GB free SSD |

A UPS (battery backup) for the server and router avoids most outages. A connection of 1 Mbps up and down is enough:
a heartbeat is a few kilobytes a minute.

## Developer console server

1 vCPU, 1 GB RAM, 10 GB disk, a public HTTPS address. It serves many shops.
