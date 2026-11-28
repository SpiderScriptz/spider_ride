# Spider Ride – e-scooter rental docks (Qbox) v1.1

## Install
1. Drop the `spider_ride` folder into your resources.
2. Give admins access (server.cfg):
   ```
   add_ace group.admin spider_ride.admin allow
   ```
   (Players with the Qbox `admin` permission are allowed too.)
3. `ensure spider_ride` **after** `ox_lib`, `ox_target`, `qbx_core` (and your keys/fuel resource).
4. Restart the server (vehicle meta files only load on resource start).

## Contents
| Path | What |
|---|---|
| `stream/srscoot.yft` | The e-scooter (bike type, `LAYOUT_BIKE_SCOOTER`) |
| `stream/sr_dock_*.ydr` | Dock props: pad, box, sliding door, 4 arm stages |
| `stream/spider_ride.ytyp` | Archetypes for the dock props |
| `data/*.meta` | vehicles / handling / carvariations for `srscoot` |
| `config.lua` | Defaults, fees, permissions, key & fuel hooks |
| `docks.json` | Created automatically – all docks placed in-game |

## In-game configurator – `/srdocks`
- **Create new dock** – a see-through dock follows your aim.
  - Mouse: aim · Scroll: rotate (hold Shift for 1°) · Arrow Left/Right: rotate 90° · Arrow Up/Down: height
  - The ring + arrow mark where the scooter is set down. **Green** = clear, **red** = something blocks the door side or the ground there isn't level.
  - Enter: place · Backspace: cancel. Then set name, stock, max stock, unlock fee, price/minute, blip, enabled.
- **Manage a dock** (list sorted by distance): teleport, move/rotate, edit name/stock/prices, refill stock, enable/disable, preview the animation (only you see it), delete.
- Changes apply instantly for every player and are saved to `docks.json` – no restart needed.
- Docks can't be moved/deleted while their animation is playing.

## Player flow
- **Rent:** target the dock → *Rent scooter*. Unlock fee is charged, the box rises, the door slides down, the arm pushes the scooter out by its rear wheel, you get the keys.
- **Return:** park within 5 m of any dock, target it → *Return scooter*. The scooter is lined up and pulled in; the trip is billed per minute at the rate of the dock you rented from (+ damage fee if damaged).
- Rentals auto-end after `Config.MaxMinutes` (late fee). Disconnecting returns the scooter to stock.

## Custom riding pose
`anim_source/sr_scooter.ycd.xml` holds two poses: `ride` (both feet on the deck) and `stop` (hands on the grips, one foot on the ground, used while standing still).
`stream/sr_scooter.ycd` is already converted and included. The XML is only kept as the editable source.

## Things to test / tune in-game
- **Rider pose:** played as a secondary anim (flag 33) so steering/throttle keep working. If the feet float or sink, the `seat_f` bone height in `escooter_export.blend` needs adjusting.
- **Seat height:** the `seat_f` bone is at 0.75 m – if the rider floats/sinks, it needs moving in `escooter_export.blend` and a re-export.
- **Handling:** `data/handling.meta` (`fInitialDriveForce`, `fInitialDriveMaxFlatVel`, `fSteeringLock`); speed is also capped by `Config.MaxSpeedKmh`.
- **Keys:** edit `Config.GiveKeys` if you don't use `qbx_vehiclekeys`.
- The dock box graphics are real geometry (~1.2 MB file); can be baked to a texture later.

## Source files
`escooter.blend` (design + animation) and `escooter_export.blend` (game-ready setup) in your Downloads folder.

## Kickstand
`srscoot.yft` has the kickstand as two extras: extra 1 = stand down, extra 2 = stand folded.
The script folds it when someone gets on and drops it when the scooter is left parked (`Config.Kickstand`).
