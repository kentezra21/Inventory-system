# Units of measure and stock taking without a scanner

For hardware shops, butcheries and anyone who sells cable by the metre, nails by the kilo or paint by the litre, and
for shops with no barcode scanner on the PC.

## Units of measure

Each product has a **Sold by** unit, chosen on its form in Inventory (and in the quick add while stock taking):

| Unit | Code | Typical use |
|---|---|---|
| Piece (default) | `pcs` | Bolts, sockets, bags of cement, anything counted |
| Metre, centimetre, millimetre | `m`, `cm`, `mm` | Cable, pipe, chain, rope |
| Kilogram, gram | `kg`, `g` | Nails by weight, meat |
| Litre, millilitre | `l`, `ml` | Paint, oil, thinners |

- **Price is per unit:** "85.00 per m". Stock, reorder levels and counts are in that unit and take decimals.
- **At the till**, tapping or scanning a measured product asks *How much?* and shows the line price as it's typed
  (2.35 m × 85.50 = 200.93). The cart line shows "2.35 m"; tap it to change the amount. Pieces keep the − / + stepper.
- **Rounding** matches the server: amounts keep 3 decimals, and each line is price × amount rounded to the cent, so an
  offline receipt and the uploaded sale always agree.
- **Receipts and history** show the unit on each line ("2.5 m x 85.00"), and each sale line keeps the unit it was sold
  in, even if the product's unit is changed later.
- **Sizes such as bolt diameter** belong in the product's name ("Galvanised bolt M8 x 50"), sold by the piece. Use a
  measured unit only when the customer buys an amount of it.
- Products made before units existed are pieces (`pcs`), so nothing changes for them.

Server: `products.unit` and `sale_items.unit` (migration 15); `unit` is accepted on `POST /products` and
`PATCH /products/{id}` and must be one of the codes above.

## Stock taking without a scanner

On the **Scan** screen (stock taking), the box takes a barcode *or* text:

- **A barcode or SKU** typed and Enter finds the product, as a scan does.
- **Part of a name**, such as the first letters ("cop" for copper cable), lists the matching products; tap one to count
  or update it. Names starting with the text come first.
- **Nothing matches:** owners, managers and stock clerks get **Add as a new product**. A short form takes the name, how
  it's sold, the price, an optional barcode and *On the shelf now*. On Pro, **Make one** creates a shop barcode (starting
  with 20) and **Print label** appears for it. A SKU is made from the name. The count is saved as received stock.
- **Employees** helping with stock taking can find and count products but not add new ones: they are told to ask a
  manager.

The same **Add a new product** is offered when receiving a delivery and the item isn't in the catalog. All of this works
the same on phones and PCs.
