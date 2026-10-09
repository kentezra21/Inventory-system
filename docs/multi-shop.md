# Owners with several shops

Each shop runs its own NK Flow server and database, so every shop keeps
selling when the internet is down. An owner with several shops has them
linked in two places: your console, and their phones.

## In the console

A shop can belong to a **business**: the owner's name for all their shops.

- **Add shop** has a **Business** field. Type an existing business (it's
  suggested as you type) to add the shop to it, or a new name to start one.
  Leave it empty for a shop on its own.
- On **Shops**, an owner's shops are listed together under their business,
  with how many are up. **Add shop here** adds another shop to that business;
  the pencil renames the business for all its shops.
- **Edit** on a shop's page moves it to another business or takes it out.
  A business with no shops left disappears.

Each shop still has its own sign-up code, plan, billing and devices: a
business only groups them. Send the owner one sign-up code per shop.

## On the owner's phone (or PC app)

The Android apps (and the Windows apps) remember every shop signed in to:

- The shop's name at the top of the app opens the **shop switcher**: tap
  another shop to go there, still signed in. **Add a shop** asks for the
  next shop's address (or scan its QR code under *Connect a phone*), then
  the owner signs in there once.
- On the sign-in screen, **Your other shops** goes back to a shop already
  set up, or removes one (✕).
- Each shop keeps its own sign-in, and the till keeps each shop's offline
  sales apart: a sale waiting to upload goes to the shop it was made in.
  Switching shops clears a sale in progress.

The owner can use the same email and password in every shop; each shop's
server has its own copy of the account.

The phone has to reach the shop's server: on the shop's Wi-Fi, or from
anywhere once shops are reachable over the internet (hosted, or through a
VPN such as Tailscale). Browser apps opened from a shop's PC belong to that
shop and have no switcher.

## API

Console: `POST`/`PATCH /control/v1/installations` take `"business": "<name>"`
(empty for none), installations return `business: {id, name}`, and
`PATCH /control/v1/businesses/{id}` `{"name": ...}` renames one. Control
migration `000004_businesses`.
