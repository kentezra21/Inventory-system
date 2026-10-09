# Receipt printing

Every till can print receipts on a thermal receipt printer, and anyone can print a receipt through the normal print
dialog. Printing works on every plan.

## Company information (once per shop, Pro)

A manager sets what every receipt shows at the top and bottom: **Inventory app → account menu (phone) or the settings
icon in the sidebar (PC) → Company information**. Editing it is part of NK Flow Pro (see
[credit-reports-hours.md](credit-reports-hours.md)).

| Field | Printed as |
|---|---|
| Company name | large, at the top |
| Address | under the name; may be two lines |
| Phone | "Tel: 0712 345 678" |
| Email, website | one line each |
| Tax / VAT number | "Tax no: P051234567X" (in Kenya, the KRA PIN) |
| Message at the bottom | e.g. "Goods once sold are not returnable"; empty prints "Thank you for shopping with us" |

The page shows a live preview on 58 mm and 80 mm paper. Tills pick up changes within about 10 minutes, and keep the
last details they fetched, so receipts printed offline still carry the shop's name.

## Setting up a till's printer

On the till: **account menu → Receipt printer**. Each till keeps its own printer.

| Printer | Where | How it connects |
|---|---|---|
| **Network printer** | Windows, Android, iOS, macOS, Linux | A thermal printer plugged into the shop router. Enter its IP address (hold the feed button while switching it on to print it). The till sends ESC/POS to port 9100; write `192.168.1.50:9101` for another port. |
| **USB or Windows printer** | Windows | A receipt printer installed in Windows, usually USB. Pick it from the list. The till sends ESC/POS straight through the Windows print queue (RAW), so the driver doesn't change it. If no driver came with the printer, install it as "Generic / Text Only". |
| **Bluetooth printer** | Android | Pair the printer in Android Bluetooth settings first (PIN usually 0000 or 1234), then pick it. Also covers the printer built into Sunmi-style handhelds ("InnerPrinter"). Android 12 and later asks for the "Nearby devices" permission the first time. |
| **Print dialog** | everywhere, including the web | Any printer through the system print dialog, as an 80 mm or 58 mm page. On a PC you can pick an installed printer to skip the dialog. Use this for office printers. |

Then choose:

- **Paper width**: 58 mm (32 characters a line) or 80 mm (48).
- **Copies per sale**: 1 to 3.
- **Print after every sale**: on by default. Off, the cashier prints from the receipt when asked.
- **Open the cash drawer on cash sales**: for a drawer plugged into a thermal printer. The drawer opens on cash sales
  even when printing after every sale is off.

**Print test page** checks the setup before saving: both ruler lines should reach the paper's edge.

## At the till

- The receipt prints while the cashier sees it on screen. A printing problem never holds up a sale: the receipt
  screen says what went wrong ("Couldn't reach the printer at 192.168.1.50…") with **Try again**.
- **Print again** on the receipt prints a copy marked **COPY**, without the change given, and never opens the drawer.
- **End of day → a sale → Print** reprints an earlier receipt as a COPY.
- Sales made offline print with the till's reference ("Ref 9F3A61C2 (not uploaded yet)") until they upload and get a
  receipt number.
- Every copy is recorded in the receipt's copy log ("Reprinted at the till"), which managers on Pro see in the receipt
  archive.

## In the receipt archive

Managers can print any receipt from **Insights → Receipts** through the print dialog. It prints as a COPY and is
logged as "Printed from the receipt archive".

## What a receipt shows

Shop details, receipt number, date and time, who served, the customer if one was recorded, each item with quantity
and price, subtotal and discount, the total, VAT included in the total per rate (and VAT-exempt items), payments, cash
handed over and change, and the message at the bottom. Characters printers can't show (accents, curly quotes) are
replaced with plain ones.

## Printers known to work this way

Any printer that understands ESC/POS: Epson TM series, Xprinter, Rongta, HPRT, Gprinter, Bixolon, and the generic
58 mm and 80 mm thermal printers sold locally. Label printers (ZPL/TSPL) aren't supported.

## API

| Endpoint | Who |
|---|---|
| `GET /api/v1/settings/receipt` | any signed-in user |
| `PUT /api/v1/settings/receipt` `{"shop_name", "address", "phone", "tax_pin", "footer"}` | owner, admin, manager |

Migration 000007 adds the `shop_settings` table. The CORS settings now allow `PUT`, which the web apps need for this
and for turning stock capture on.

## Not yet

- Logos and QR codes on receipts.
- KRA eTIMS fiscal receipts: the receipt shows the shop's PIN and VAT, but isn't signed by a KRA control unit.
- Bluetooth printing from iPhones (iOS only allows Bluetooth printers made for Apple); use a network printer.
