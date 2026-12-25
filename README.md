# Leela

Monitor sistem macOS ringan di menu bar untuk memantau kesehatan SSD (TBW), kecepatan internet real-time, penggunaan kuota bulanan, baterai, dan performa dasar Mac.

Leela dibuat sebagai proyek pertama untuk kebutuhan sehari-hari: menjaga umur pakai SSD yang sekarang jadi penyimpanan utama di hampir semua komputer, sekaligus mengontrol pemakaian data internet terutama saat sedang tethering dari HP.

## Kenapa Leela Dibuat?

Hampir semua Mac modern memakai SSD yang umurnya sangat bergantung pada TBW (Terabytes Written) — batas total data yang bisa ditulis ke SSD sebelum sel memorinya mulai menurun, dan angka TBW ini berbeda-beda tergantung kapasitas serta spesifikasi SSD. Aktivitas harian seperti cache browser, swap memory, atau edit file besar diam-diam terus menulis data ke SSD.

Di sisi lain, buat yang sering kerja di luar pakai tethering hotspot, tidak ada cara bawaan yang praktis di macOS untuk langsung melihat kecepatan download dan upload saat ini, total pemakaian internet bulan ini, serta riwayat per interface. Leela menyatukan semuanya di menu bar tanpa langganan.

## Fitur Utama

- **Kesehatan SSD & TBW (NVMe SMART):** Total Bytes Written (TBW), Data Units Written dengan pemisah ribuan koma, Wear / Percentage Used, dan Available Spare.
- **Kecepatan Internet & Kuota Bulanan:** Live speed download dan upload di menu bar dan dashboard, deteksi koneksi aktif (Wi-Fi atau LAN / Ethernet), ringkasan bulanan dengan bar proporsional, serta riwayat per interface yang disimpan lokal di `wifi_usage.json`.
- **Dashboard Ringkas:** Grid cepat untuk CPU, RAM, Disk Free, SSD TBW, Battery & Cycle Count, Power / Adapter, dan Internet.
- **Baterai & Daya:** Persentase daya, status pengisian, Cycle Count, FCC / Design Capacity (mAh), Current Capacity, Voltage, Amperage, Adapter Wattage, dan estimasi Battery Power (W).
- **Performa & Info Sistem:** Active Cores / Total Logical Cores dan Uptime (tanpa memalsukan angka suhu jika sensor tidak melaporkannya).
- **Tampilan & Kenyamanan:** Gaya Liquid Glass dengan toggle Light / Dark / System, polling ringan 3.0 detik, format angka ribuan koma standar internasional, dan tab About berisi info perangkat dinamis, path folder data lokal (dengan Copy Path), serta Instagram `@firmanmawlana`.

## Persyaratan Sistem

- macOS 14 (Sonoma) atau lebih baru
- Mac Apple Silicon (M1 / M2 / M3 / M4) — diuji di MacBook Pro M1 Pro
- Opsional: `smartmontools` (`smartctl`) lewat Homebrew untuk pembacaan NVMe SMART yang lengkap

## Cara Install & Menjalankan

### Pakai File Rilis
1. Unduh `Leela-macOS.zip` dari halaman Releases.
2. Ekstrak dan pindahkan `Leela.app` ke `Applications`.
3. Buka `Leela.app` — ikon dan metriknya muncul di menu bar kanan atas.

### Build dari Source
Unduh atau clone repositori ini, masuk ke foldernya, lalu jalankan:

    swift build -c release
    mkdir -p "Leela.app/Contents/MacOS"
    cp .build/release/FMStatsApp "Leela.app/Contents/MacOS/Leela"
    chmod +x "Leela.app/Contents/MacOS/Leela"
    open "Leela.app"

## Privasi & Data Lokal

Semua data disimpan lokal di `~/Library/Application Support/Leela/` tanpa dikirim ke server mana pun.

## Kontak

Firman Maulana — Instagram: @firmanmawlana

## Lisensi

MIT License.
