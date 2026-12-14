# Anapurna Pure Veg — Food Delivery

Online ordering and in-house delivery for Anapurna Pure Veg, Kothrud, Pune.

| Folder | What |
|---|---|
| `backend/` | Django 5.2 + DRF + Channels (WebSockets) + Celery |
| `apps/customer_app/` | Flutter customer app (Android) — `com.anapurnapureveg.customer` |
| `apps/rider_app/` | Flutter rider app (Android) — `com.anapurnapureveg.rider` |
| `docs/brand/` | Logo (placeholder — replace with the real one) |
| `tools/` | Helper scripts (brand asset generator) |

Brand colours: green `#2E7D32`, off-white `#FAF8F0`, accent gold `#C8A03C`.

## Backend — local setup

```powershell
cd backend
py -3.11 -m venv .venv
.venv\Scripts\python -m pip install -r requirements.txt
copy .env.example .env
.venv\Scripts\python manage.py migrate
.venv\Scripts\python manage.py seed_demo          # 20 dishes, 4 riders, restaurant settings
.venv\Scripts\python manage.py createsuperuser    # phone + password
.venv\Scripts\python manage.py runserver 0.0.0.0:8000
```

- Admin panel: http://localhost:8000/admin/
- API docs (Swagger): http://localhost:8000/api/docs/
- Tests: `.venv\Scripts\python -m pytest`

Without `DATABASE_URL` / `REDIS_URL` the backend uses SQLite and an in-memory
channel layer. For Postgres + Redis: start Docker Desktop, run `docker compose up -d`
in the repo root, and uncomment both URLs in `backend/.env`.

### Demo accounts (local only)
| Role | Phone | Password |
|---|---|---|
| Admin | 9999999999 | admin@123 |
| Riders | 9000000001 – 9000000004 | rider@123 |

## Customer app

```powershell
cd apps\customer_app
flutter pub get
flutter run                                   # emulator → talks to http://10.0.2.2:8000
flutter run --dart-define=API_BASE_URL=http://<your-PC-LAN-IP>:8000   # real phone on same Wi-Fi
flutter test
```

For a real phone, also add your PC's LAN IP to `ALLOWED_HOSTS` in `backend/.env`.

**Login in development:** there is no SMS provider yet, so the OTP is printed in the
Django server console and shown in a snackbar in the app (only while `DEBUG=True`).

## Kitchen board (restaurant tablet / PC)

Open **http://localhost:8000/kitchen/** and log in with a staff account (e.g. the admin).
Tap **🔔 Enable sound** once (browsers block sound until you click). New orders chime every
4 seconds until accepted. Columns: New → In kitchen → Ready → On the way; one tap moves an
order forward, and the dropdown assigns a rider. Rejecting a prepaid order refunds it automatically.

## Rider app

```powershell
cd apps\rider_app
flutter run                    # log in with a rider account, e.g. 9000000001 / rider@123
```

Go **on duty** → the app shares GPS every ~10 s (with an "On duty" notification so it keeps
working with the screen off). Assigned orders appear live; **Picked up** → **Delivered**
(COD asks to confirm cash collected). Customers see the rider moving on their tracking map.
Rider accounts are created by the owner in Django admin → Users (role = Rider, set a password).

## End-to-end test (one PC)

1. `runserver 0.0.0.0:8000`, open `/kitchen/`, enable sound.
2. Customer app (emulator): add dishes → checkout → Cash on delivery → place order. Kitchen chimes.
3. Kitchen: Accept → Start preparing → assign *Rahul Patil* → Mark ready.
4. Rider app (second emulator or phone): log in as 9000000001, go on duty, Picked up → Delivered.
5. The customer app's tracking screen follows every step live, with the rider on the map.

**Online payment:** add Razorpay *test* keys to `backend/.env` and restart. Pay with test UPI
`success@razorpay`, or a test card from Razorpay's docs (Payments → Test card details). Unpaid orders are
cancelled after 15 minutes by `manage.py expire_unpaid_orders` (schedule it every 5 minutes
in production).

## API
| Method | Path | |
|---|---|---|
| GET | `/api/menu/categories/` | Active categories |
| GET | `/api/menu/items/?category=<slug>&search=` | Menu with variants & add-ons |
| GET | `/api/restaurant/` | Address, hours, fees, open/closed |
| POST | `/api/restaurant/delivery-check/` | `{latitude, longitude}` → within 20 km? |
| POST | `/api/auth/otp/request/` | `{phone}` → sends OTP (5 min validity, 30 s resend cooldown) |
| POST | `/api/auth/otp/verify/` | `{phone, code}` → JWT + user; creates the customer on first login |
| POST | `/api/auth/token/` | Phone + password → JWT (staff/riders) |
| GET/PATCH | `/api/auth/me/` | Current user |
| CRUD | `/api/auth/addresses/` | Saved addresses (rejected outside the delivery radius) |
| POST | `/api/orders/quote/` | Cart → server-side price breakdown + blocking errors |
| POST | `/api/orders/` | Place order; online orders return Razorpay checkout options |
| GET | `/api/orders/`, `/api/orders/<id>/` | My orders / detail with timeline + rider position |
| POST | `/api/orders/<id>/cancel/` | Customer cancel (while unpaid or "placed") |
| POST | `/api/orders/<id>/status/` | Staff: next status (state machine enforced) |
| POST | `/api/orders/<id>/assign/` | Staff: `{rider_id}` |
| GET | `/api/staff/orders/`, `/api/staff/riders/` | Kitchen board data |
| POST | `/api/payments/razorpay/start/` | `{order_id}` → checkout options (retry) |
| POST | `/api/payments/razorpay/verify/` | Checkout success → signature check → order goes to kitchen |
| POST | `/api/payments/razorpay/webhook/` | Razorpay server-to-server events (HMAC-verified) |
| GET | `/api/rider/me/`, `/api/rider/orders/` | Rider profile, assigned + delivered today |
| POST | `/api/rider/duty/`, `/api/rider/location/` | On/off duty, GPS position |
| POST | `/api/rider/orders/<id>/pickup/`, `.../deliver/` | Delivery steps |
| POST/DELETE | `/api/notifications/devices/` | Register/remove FCM token |
| WS | `/ws/orders/<id>/?token=<access>` | Live status + rider location for one order |
| WS | `/ws/kitchen/` | Staff: new orders, updates, rider positions |
| WS | `/ws/rider/?token=<access>` | Rider: assignments and status changes |

## Roadmap
- **Sprint 1 (done):** project setup, data models, admin, menu API, branded menu screen
- **Sprint 2 (done):** phone OTP login, addresses + map picker, cart, checkout, place order (COD), live order tracking
- **Sprint 3 (done):** Razorpay (verify, webhook, refunds, expiry), kitchen board with sound, rider app with live GPS, push notification backend
- **Before launch:** Firebase project → push in both apps; SMS provider for OTP; Google/Ola Maps key; client's live Razorpay keys
- **Sprint 4:** testing, UAT with the owner, deployment, Play Store
