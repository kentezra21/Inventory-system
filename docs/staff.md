# Employees, managers and staff accounts

Staff make their own accounts with a **join code**. The owner hands out codes
for managers; managers (and the owner) hand out codes for employees. Every
employee can sell at the till. A manager decides, person by person, who may
also help with stock taking in the Inventory app.

The owner's own account is made when NK Flow is installed at the shop (see
[installation.md](installation.md)).

## Adding someone

1. In Inventory, open **Settings → Staff** (the gear on the PC, the account
   menu on a phone) and tap **Add staff** (the owner) or **Add employee**
   (a manager).
2. The owner chooses **Employee** or **Manager**. For an employee, turn on
   **Can help with stock taking** if they should use Inventory too (you can
   change this later).
3. Give them the join code shown, like `K7QM-4XPT`. It works once, for 7 days,
   and isn't shown again; unused codes are listed and can be cancelled.
4. On the sign-in screen of NK Flow POS or Inventory, they tap
   **New staff? Join with a code**, enter the code, their name, email and a
   password, and are signed in.

## What each account can do

| | Till (POS) | Inventory app |
|---|---|---|
| Employee | Sell; their own sales and end of day | Nothing: "Your account is for the till" |
| Employee with Inventory on | Same | Only while **stock capture** is on: scan a barcode and count stock, and the stock list. No dashboard, insights, products, costs, history or settings. While capture is off: "Stock taking is off" |
| Manager | Everything | Everything, and adding employees |
| Owner | Everything | Everything, and adding managers |

The app checks every 15 seconds, so turning Inventory or stock capture on or
off takes effect on the employee's phone without signing out. The server
enforces the same rules: stock entry by an employee without Inventory access
answers 403 `no_inventory_access`, and by anyone while capture is off,
403 `capture_mode_off`.

## Disabling an account

On the Staff page, **⋮ → Disable account** signs the person out of every
device and stops them signing in. **Enable account** undoes it. Their past
sales keep their name. Managers disable employees; only the owner (or an
admin) disables managers. Nobody can disable their own account.

## API

`POST /auth/join`, `GET /staff`, `PATCH /staff/{id}`, `POST /staff/invites`
(`{"role": "cashier" | "manager", "inventory_access": bool}`),
`DELETE /staff/invites/{id}`: see the OpenAPI spec (`/docs` on a development
server). Migration `000009_staff` adds `users.inventory_access` and the
`staff_invites` table (codes stored hashed, with the role they make).
