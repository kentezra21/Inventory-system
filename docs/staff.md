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

## Passwords

- **Changing your own:** account menu → **Change password** (in the till, and in
  Inventory; on a PC it's under the help button next to your name). It asks
  for your current password and a new one of 8 characters or more. You stay
  signed in on that device; every other phone or computer you use is signed
  out and needs the new password.
- **Someone forgot theirs:** on the Staff page, **⋮ → Reset password** and
  choose a new one for them; tell it to them in person. They're signed out
  everywhere. Managers reset employees' passwords; only the owner (or an
  admin) resets a manager's.
- **The owner forgot theirs:** NK Flow (the developer) makes a one-time reset
  code in the console (**the shop → Owner password reset**). On the sign-in
  screen the owner taps **Forgot password?** and enters their email, the code
  and a new password. The code works once, for 24 hours, only for that shop,
  and the shop's server must be online to check it.

Changing a password needs the shop's server, so it doesn't work while a till
is offline.

## API

`POST /auth/join`, `POST /auth/password`, `POST /auth/owner-reset`, `GET /staff`, `PATCH /staff/{id}`,
`POST /staff/{id}/password`, `POST /staff/invites`
(`{"role": "cashier" | "manager", "inventory_access": bool}`),
`DELETE /staff/invites/{id}`: see the OpenAPI spec (`/docs` on a development
server). Migration `000009_staff` adds `users.inventory_access` and the
`staff_invites` table (codes stored hashed, with the role they make).
