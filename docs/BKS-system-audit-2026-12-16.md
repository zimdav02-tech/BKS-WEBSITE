# BKS Investment Group — System Audit Report

**Document type:** Technical reference  
**Product:** BKS Enterprise Core (customer portal, public site, and admin console)  
**Repository state reviewed:** application source and `supabase/migrations`  
**Audit date:** 16 December 2026 (Africa/Lusaka)  
**Status of this document:** Stage 1 reference. No application files, authentication, branding, navigation, database structures, or records were changed in order to produce it.  
**Live data:** Production row counts were not queried. Classifications describe what the code and migrations do, not how many rows are currently stored.

This report is the reference for later development. Later stages should extend the behaviour described here. They should not replace working authentication, rewrite navigation or colours, or substitute sample records for database rows.

---

## 1. How to read the classifications

Each capability is one of four states.

| State | Meaning |
| --- | --- |
| Functional | A user can complete the action in the interface, and the action reads or writes the real database under the current policies. |
| Partial | Tables, policies, or screens exist, but a required step is missing, unwired, or only available to staff inside another screen. |
| Broken | The screen exists and presents an outcome that is false, links to a route that does not exist, or calls storage that was never created. |
| Missing | The product brief asks for it, and there is no working interface. A table or unused function may already exist. |

Of the 28 capabilities in the register below: **7 functional, 9 partial, 5 broken, 7 missing.**

---

## 2. Executive summary

The application is a TanStack Start site backed by Supabase. It already has a real staff console for apartments, vehicles, and booking administration, plus live Operations and Executive dashboards. Customers can sign in and read their own bookings, itinerary, and airport transfers, and they can send a support message.

The commercial loop is open. Nothing in the interface inserts a booking, a payment, or a service request. “Book this service”, “New booking”, and the contact form do not create database rows. Admin confirmation sets a booking to approved without a verified payment. The admin home page still shows fixed figures and sample booking rows.

Two storage buckets named by policy, `payment-proofs` and `customer-documents`, are never created. Payment review code exists and is never called from a screen. Customers can, at the database layer, insert a payment that is already approved.

The next work should tighten payment rules, stop the false admin home and contact success, then add booking and proof-upload forms on the tables that already exist.

---

## 3. System map

### 3.1 Stack

| Layer | What is in the repository |
| --- | --- |
| UI | React 19, TanStack Router and TanStack Start, TanStack Query, Tailwind 4, Radix UI |
| Data | Supabase client in the browser. Generated types in `src/integrations/supabase/types.ts` (behind the latest migrations) |
| Auth | Supabase email and password, password reset, Google through Lovable cloud auth |
| Server | `src/server.ts` only normalises catastrophic SSR errors. There are no booking or payment API routes and no Supabase Edge Functions |
| Realtime | Postgres changes on bookings, notifications, messages, payments, transfers, booking services, conversations, activity, and service requests |

### 3.2 Public routes

| Route | Behaviour |
| --- | --- |
| `/` | Marketing home. Hero, reasons, static testimonials, partner names, service cards. |
| `/about` | Static story and values. |
| `/services` | Nine services from `src/data/services.ts`. |
| `/services/$slug` | Static detail, highlights, and FAQs. “Book this service” goes to `/auth`. Furnished apartments also render the live catalogue. |
| `/contact` | Quote form. Shows a success toast after 700ms and does not persist the message. |
| `/auth` | Sign in, register, forgot password, Google. |
| `/reset-password` | Sets a new password after the email link. |

There are no Gallery, News, Testimonials, or FAQ routes. Those items exist only as static copy on the home page or inside a service page.

### 3.3 Customer portal

Parent route `/_authenticated` requires a Supabase user. Staff who open `/auth` are sent to `/admin`. Everyone else is sent to `/portal`.

| Route | Behaviour |
| --- | --- |
| `/portal` | Live counts and the next trip from the signed-in user’s rows. Links to `/portal/payments` and `/portal/notifications`, which are not routes. |
| `/portal/bookings` | Searchable list of the user’s bookings. Read only. |
| `/portal/itinerary` | Timeline built from booking services. |
| `/portal/transfers` | Airport transfers with stage timeline, driver, and vehicle. Read only. |
| `/portal/support` | One support conversation. Text messages work over realtime. File attachments upload to a bucket that migrations do not create. |

Not present as routes: payments, invoices, notifications, profile, settings, saved services, documents, reviews, requests.

### 3.4 Admin console

`/admin` requires a staff role (`super_admin`, `admin`, `manager`, `support`, `finance`, or `operations`). The shell signs the user out after 15 minutes of inactivity.

| Route | Behaviour |
| --- | --- |
| `/admin` | Command centre with **fixed** KPI text and sample rows. Not a live query. |
| `/admin/operations` | Live operations centre from bookings, payments, requests, transfers, and vehicles. |
| `/admin/executive` | Period revenue and activity from the same live tables. |
| `/admin/bookings` | Review, confirm, reject, cancel, reschedule, assign property or vehicle, set a driver name, add an internal note. |
| `/admin/apartments` | Inventory, images, rates, holds, blackouts, availability. |
| `/admin/vehicles` | Fleet profile, images, maintenance, assignments, computed status. |
| `/admin/$module` | Shell for every other sidebar item. “New record” and “Refresh data” toast success and write nothing. |

Sidebar items that hit the shell: Airport Transfers, Calendar, Real Estate, Construction, Cargo & Logistics, BKS Get Cash, Customers, Payments, Support Centre, Employees, Reports & Analytics, Website CMS, Notifications, Audit Logs, Settings.

The global admin search box has no query.

---

## 4. Capability register

| # | Area | Capability | State | Evidence |
| --- | --- | --- | --- | --- |
| 1 | Public site | Home, About, services catalogue and service pages | Functional | Static routes and `src/data/services.ts`. Prices and FAQs are in code, not a CMS. |
| 2 | Public site | Live furnished-apartment catalogue | Functional | `LiveApartments` reads `apartments` and `apartment_day_status`. The section stays hidden until real rows exist. |
| 3 | Public site | Live fleet on Car Hire | Broken | `FleetAvailability` reads vehicles. The car-hire service page never mounts it. |
| 4 | Public site | Contact and quote capture | Broken | The form waits 700ms, toasts “Message sent”, and resets. No insert into `service_requests`. |
| 5 | Authentication | Customer sign-in, registration, reset, Google | Functional | `src/routes/auth.tsx` and `src/routes/reset-password.tsx`. |
| 6 | Authentication | Staff gate and designated super admin | Functional | `loadMyStaffAccess` calls `ensure_designated_super_admin`, then reads `user_roles`. |
| 7 | Authentication | Role-scoped admin powers | Partial | Nine roles exist. `is_staff()` treats five operational roles as identical. Driver and housekeeping have no workspace. |
| 8 | Bookings | Customer booking submission | Missing | No `.insert` into `bookings` anywhere in `src`. Book actions link to `/auth` or a marketing page. |
| 9 | Bookings | One reference across several services | Missing | `booking_services.kind` can hold apartment, vehicle, transfer, tour, cargo, logistics, get cash, construction, and property. No form creates that bundle. |
| 10 | Bookings | Admin review, assign, reschedule, notes | Partial | `BookingsDashboard` performs those actions. Confirm sets `approved` before any payment. Assignment does not advance `driver_assigned` or `apartment_ready`. |
| 11 | Inventory | Apartment inventory, images, blackouts, overlap rules | Functional | `ApartmentsDashboard`, `is_apartment_available`, and `booking_services_no_overlap`. |
| 12 | Inventory | Fleet profile, maintenance, and live status | Functional | `VehicleDashboard`, `vehicle_maintenance`, and `compute_vehicle_status`. |
| 13 | Transfers | Customer transfer tracking | Partial | Portal lists `airport_transfers`. Customers cannot insert a transfer. RLS allows staff writes only. |
| 14 | Transfers | Admin transfer workspace | Partial | A driver name can be saved on the booking detail. `/admin/transfers` is the empty shell. Saving a name does not change `transfer_stage`. |
| 15 | Payments | Proof upload by the customer | Missing | `payments.proof_path` exists. There is no upload control. Policies name bucket `payment-proofs`, which is never created. |
| 16 | Payments | Admin verification | Broken | `useUpdatePayment` is defined in `useAdminData.ts` and called from no screen. Booking detail only prints status. |
| 17 | Payments | Invoices and receipts | Missing | `invoice_url` and `receipt_url` columns only. No generator and no invoice or receipt table. |
| 18 | Payments | Bank transfer, mobile money, and cards | Missing | `payments.method` is free text. No provider integration. |
| 19 | Notifications | Customer notification inbox | Broken | Triggers insert `notifications`. The dashboard links to routes that do not exist. No control sets `is_read`. |
| 20 | Notifications | Admin notification centre | Partial | Operations and Executive list recent rows. `/admin/notifications` is a shell. New-request alerts link to `/admin/requests`, also a shell. |
| 21 | Support | Customer and admin chat | Partial | The customer can send messages. Admin Support is a shell, so staff have no reply screen. Attachments target bucket `customer-documents`, which is never created. |
| 22 | Requests | Cargo, Get Cash, construction, property, tours | Partial | `service_requests` and notify triggers exist. `useUpdateRequest` is unused. No customer form and no triage screen. |
| 23 | Portal | Profile, documents, saved services, reviews | Missing | Tables and read hooks exist. No edit profile, settings, document vault, save button, or review form. |
| 24 | Admin | Customers, employees, calendar, CMS, reports, settings, audit viewer | Missing | Those sidebar entries render `AdminModulePage`. |
| 25 | Admin | Home command centre | Broken | Hardcoded KPIs and sample references. The live position is on Operations and Executive. |
| 26 | Admin | Operations Centre and Executive Dashboard | Functional | Both aggregate live tables and invalidate on realtime changes. |
| 27 | Database | RLS, realtime, and generated types | Partial | RLS is on. `types.ts` omits `vehicle_maintenance` and later apartment and vehicle columns. Screens cast those writes as `never`. |
| 28 | Layout | Responsive public, portal, and admin shells | Partial | Mobile sheets and `sm` / `lg` grids exist. Data tables scroll horizontally. |

---

## 5. What is fully functional

Keep these. Later work should call them, not replace them.

### 5.1 Authentication and session

- Email and password sign-in and registration.
- Password reset email to `/reset-password`.
- Google sign-in through the Lovable auth helper, returning to `/auth`.
- New users receive a `profiles` row and the `customer` role from `handle_new_user`.
- A designated email, hardcoded in the SQL functions, is granted `super_admin` on signup and can claim that role through `ensure_designated_super_admin`. Triggers block removal of that role and block other users from disabling that profile. This audit does not repeat the address; it lives in `handle_new_user`, `protect_super_admin_role`, and `ensure_designated_super_admin`.
- Unauthenticated visits to portal or admin redirect to `/auth`.
- Non-staff visits to `/admin` redirect to `/portal`.
- The admin shell signs out after 15 minutes without activity.

### 5.2 Apartments

Staff can create and edit apartments, upload images to the public bucket `apartment-images`, set nightly rate, amenities, house rules, map URL, unit type, and a hold (`maintenance` or `unavailable`). Blackout dates are stored in `apartment_blackouts`. `is_apartment_available` and a trigger reject overlapping stays. `apartment_day_status` exposes a public day status without customer names. The furnished-apartments page renders that catalogue when rows exist.

### 5.3 Vehicles

Staff can create and edit vehicles, upload images to `vehicle-images`, record maintenance in `vehicle_maintenance`, and place a service hold. `compute_vehicle_status` derives `available`, `reserved`, `assigned`, `in_use`, `maintenance`, or `unavailable` from the hold and from open bookings and transfers. Guards reduce double-booking a vehicle.

### 5.4 Booking administration (given a row already exists)

From `/admin/bookings` a staff user can:

- Filter and open a booking.
- Confirm, reject, or cancel it.
- Set status to pending, approved, in progress, completed, or cancelled.
- Reschedule start and end, and shift service timestamps that already have instants.
- Assign an apartment or vehicle on an existing `booking_services` row.
- Type a driver name onto an existing airport transfer.
- Add an internal note, stored as an audit log entry rather than on the booking row.
- See payments that already exist. The screen does not verify them.

Confirm writes `status = approved` and, only when the current stage is `submitted`, `stage = approved`. Completed sets stage `completed`. Pending sets stage `submitted`. No other stage is set by the screen.

### 5.5 Live leadership dashboards

`/admin/operations` and `/admin/executive` read bookings, payments, service requests, transfers, profiles, apartments, and vehicles. They are the accurate operational picture. The home page is not.

### 5.6 Customer read models

When rows exist for the signed-in user, the portal dashboard, bookings list, itinerary, and transfer tracker render them, including empty states. Booking and request triggers insert `notifications` and `activity_events` on insert and on status change. Those triggers do nothing until a row is created.

### 5.7 Support text messages

Opening Support creates one `conversations` row if needed and inserts `messages`. The thread subscribes to realtime. This is text only until the document bucket exists, and staff have no screen from which to reply.

---

## 6. Booking, payment, and notification workflow

### 6.1 Intended sequence

The product brief describes: customer submits, booking created, admin reviews, awaiting payment, payment uploaded, payment verified, booking confirmed, driver assigned, apartment assigned, customer arrives, booking completed. Each step should notify the customer.

### 6.2 What the database can represent

`booking_status`: `pending`, `approved`, `in_progress`, `completed`, `cancelled`.

`booking_stage`: `submitted`, `approved`, `payment_verified`, `driver_assigned`, `apartment_ready`, `arrival`, `completed`.

There is no stage for “awaiting payment” or “payment uploaded”. Payment state lives on `payments.status`: `pending`, `under_review`, `approved`, `rejected`, `refunded`.

`transfer_stage`: `flight_scheduled`, `driver_assigned`, `driver_en_route`, `driver_waiting`, `picked_up`, `completed`.

References are generated in the database: bookings use `BKS-` + year + a six-digit sequence from `booking_ref_seq` (the sequence starts at 245). Requests use `BKS-REQ-` plus eight characters.

### 6.3 What actually happens today

1. The customer cannot submit a booking or a request from the site.
2. If a booking row is inserted by some other means, staff are notified and the customer gets an activity event.
3. Staff can mark it approved immediately. That does not require a payment, and it does not set `payment_verified`.
4. The customer has no screen to upload proof, choose bank or mobile money, or see an invoice.
5. Staff have no button that calls `useUpdatePayment`.
6. Assigning a driver writes `driver_name` only. It does not set the transfer stage or the booking stage.
7. Assigning an apartment writes `apartment_id` only. It does not set `apartment_ready`.
8. Status changes do notify the customer, with a link to `/portal/bookings`, which exists.
9. Request status changes link the customer to `/portal/requests`, which does not exist.

Currency on the public service cards is US dollars (`$65 / day` and similar). Booking and payment defaults are `ZMW`.

---

## 7. Notifications and communication

| Channel | State |
| --- | --- |
| In-app `notifications` | Written by `bookings_notify` and `service_requests_notify` through `notify_staff` (security definer, not callable by clients). |
| Customer inbox | No page. Dashboard links 404. Nothing marks `is_read`. The portal sidebar badge looks for a nav item titled “Notifications”, and the nav has no such item. |
| Admin inbox | Counts appear on Operations and Executive. The notification centre route is a shell. |
| Support chat | Customer send works. Admin reply UI does not. Participants may update any message in the thread, including another person’s body. |
| Email or SMS | Only Supabase auth mail (signup confirmation and password reset). No booking or payment email. |
| Contact desk | Phone, email, and address on the contact page are placeholder copy (`+260 000 000 000`, a generic email, “Business District, Head Office”). The form does not store the enquiry. |

`notify_staff` inserts one notification per user who holds any of: `super_admin`, `admin`, `manager`, `support`, `finance`, `operations`.

---

## 8. Database

### 8.1 Tables that exist

`profiles`, `user_roles`, `audit_logs`, `apartments`, `apartment_blackouts`, `vehicles`, `vehicle_maintenance`, `bookings`, `booking_services`, `airport_transfers`, `payments`, `documents`, `notifications`, `conversations`, `messages`, `reviews`, `saved_services`, `activity_events`, `service_requests`.

Storage buckets created by migrations: `apartment-images`, `vehicle-images` (both public read).

Storage buckets named by policy and **not** created: `payment-proofs`, `customer-documents`.

### 8.2 Relationships that are enforced

- `booking_services.booking_id`, `apartment_id`, `vehicle_id`
- `airport_transfers.booking_id`, `vehicle_id`, `user_id` → `auth.users`
- `payments.booking_id`, `payments.user_id` → `auth.users`
- `messages.conversation_id`
- `reviews.booking_id`
- `vehicle_maintenance.vehicle_id`
- `apartment_blackouts.apartment_id`
- `service_requests.user_id` and `assigned_to` → `auth.users` (nullable user, so a future anonymous enquiry can omit it; the insert policy currently requires `user_id = auth.uid()`, so anonymous inserts still fail)

`profiles.id` and `user_roles.user_id` are not declared as foreign keys to `auth.users`. The signup trigger is what keeps them aligned.

### 8.3 Enums

`app_role`, `booking_status`, `booking_stage`, `payment_status`, `transfer_stage`, `service_kind`, `document_category`, `request_status`, `request_type`, `vehicle_status`, `maintenance_status`.

### 8.4 Functions worth preserving

`has_role`, `is_staff`, `is_super_admin`, `handle_new_user`, `ensure_designated_super_admin`, `grant_designated_super_admin`, `protect_super_admin_role`, `protect_super_admin_profile`, `notify_staff`, `bookings_notify`, `service_requests_notify`, `apartment_busy_ranges`, `apartment_day_status`, `is_apartment_available`, `compute_vehicle_status`, `apply_vehicle_status`, overlap and vehicle-conflict guards, `log_row_audit`.

`audit_logs_immutable()` is created and then revoked from clients. No trigger calls it. Immutability today is only the missing UPDATE and DELETE grants.

### 8.5 Generated types are stale

`src/integrations/supabase/types.ts` does not include `vehicle_maintenance`, `vehicle_status`, `maintenance_status`, apartment `unit_type` and `hold_reason`, or the later vehicle columns (`make`, `model`, `year`, `mileage`, `fuel_type`, `hourly_rate`, `notes`, `service_hold`, `status`). Apartment and vehicle saves cast payloads as `never`. `apartment_day_status` is also absent from the generated `Functions` block. Regenerate types after the next migration. Do not hand-edit that file as a substitute for the database.

### 8.6 Tables the product brief still does not have

Invoices, receipts, employees, drivers, properties, construction projects, tours, loan applications as their own table, gallery, news, testimonials, website settings.

Cargo, Get Cash, construction, real estate, and tours are already representable as `service_requests` (`type` plus `details` JSON, budget, preferred date, contact fields, staff notes, assignee). Add a dedicated table only when that shape cannot hold the record.

### 8.7 Realtime publication

Added in migrations: `messages`, `notifications`, `bookings`, `service_requests`, `payments`, `airport_transfers`, `booking_services`, `conversations`, `activity_events`. Apartment catalogue refresh also depends on row updates via `touch_booked_apartment`.

There is no payment-status trigger that notifies the customer or moves `booking_stage` to `payment_verified`.

---

## 9. Security

Row Level Security is enabled on the application tables. Authentication should stay as it is. The gaps below are policy fixes, not a new login system.

| Severity | Issue | Where | Effect |
| --- | --- | --- | --- |
| High | A customer can approve their own payment | `payments` INSERT and UPDATE policies | INSERT checks only `user_id = auth.uid()`, so `status` may be `approved` on insert. UPDATE of a `pending` or `rejected` row checks the owner and does not freeze `status`, `amount`, `reviewed_by`, or `reviewed_at`. |
| High | Proof and document buckets do not exist | Storage policies versus bucket inserts | Policies expect `payment-proofs` and `customer-documents`. Migrations insert only `apartment-images` and `vehicle-images`. Uploads fail. |
| Medium | Audit log inserts are client-writable | `audit_logs` INSERT | `actor_id` must be the caller. `action` and `details` are free text. The immutability function is not attached. |
| Medium | Any participant can rewrite a chat message | `messages` UPDATE | The policy checks conversation membership, not the sender, and does not limit the change to `read_at`. |
| Medium | Staff roles are not separated | `is_staff()` | Support can update payments and delete bookings. Finance can do the same. `driver` and `housekeeping` are not staff and have no policies of their own. Role changes remain limited to `super_admin`. Profile updates by staff are limited to `super_admin` and `admin`. |
| Low | Catalogue rows are world-readable | `apartments` and `vehicles` SELECT using `true` | Public read is intended for the catalogue. It includes later columns such as vehicle `notes` and `mileage`. |
| Low | Customers can insert their own notifications and activity | Matching ALL / INSERT policies | A customer can forge personal alerts. They cannot insert another user’s notification unless they are staff. |
| Low | Booking amounts are client-trusted once inserts are added | `bookings` INSERT and `booking_services` INSERT | The policies check ownership, not price. The first booking form must not let the browser choose `total_amount` without a server or database check. |

Other notes:

- The anon key is the publishable Supabase key, which is expected in the client. No service-role key is used in `src`.
- `logAudit` in the client writes the acting user. Database triggers also write `log_row_audit` for status changes on bookings, payments, requests, and transfers.
- Internal booking notes are audit rows (`action = booking.note`), not a private column. Anyone who can insert audit logs can add a note-shaped row for themselves. Staff can read all audit logs.

---

## 10. Responsive layout

Public, portal, and admin shells are built mobile-first in the sense that navigation collapses:

- Public header: desktop links from `lg`, a full-screen menu below that, with service shortcuts.
- Portal: fixed sidebar from `lg`, a sheet menu below that, and a bottom quick-action sheet.
- Admin: collapsible sidebar, sheet menu on small screens, 15-minute idle sign-out.
- Auth: two columns from `lg`, a single column below that.
- Data tables (`My Bookings`, admin booking lists, the fake home table) use horizontal scroll rather than a stacked mobile layout.

This is a usable responsive shell, not a finished mobile operations product. Dense admin tables will be awkward on a phone until those screens are revisited. Do not redesign navigation while fixing them.

---

## 11. Defects to correct before new features

1. **Admin home presents fiction as operations.** `src/routes/_authenticated/admin/index.tsx` renders fixed strings, including 18 bookings today, 1,284 customers, ZMW 126K, ZMW 2.84M, and rows such as `BKS-2026-104821` / “Chanda Holdings”. Replace those with the aggregates Operations already computes. Do not add more sample rows.
2. **Contact success is false.** Persist the form into `service_requests` (type `enquiry`) or stop claiming the message was sent.
3. **Portal links 404.** `/portal/payments` and `/portal/notifications` are linked from the live dashboard and have no routes. Request notifications target `/portal/requests`.
4. **Payment review is dead code.** `useUpdatePayment` updates `status`, `reviewed_by`, and `reviewed_at`, then writes an audit entry. No button calls it. Booking detail only shows a status pill.
5. **Car hire hides a finished catalogue.** Mount `FleetAvailability` on the car-hire service page. It already filters out maintenance and unavailable vehicles.
6. **Placeholder modules claim work happened.** `src/routes/_authenticated/admin/$module.tsx` toasts “Workspace ready” and “Data refreshed” with no query. Leave the route in place and replace the body per module, starting with payments, requests, support, transfers, customers, notifications, and audit logs.
7. **Stage machine skips payment.** Confirm must not mean “paid”. Advance `payment_verified` only from a verified payment. Advance `driver_assigned` and `apartment_ready` when those assignments are saved.

---

## 12. Recommended implementation plan

Each phase extends current routes and tables. It does not replace sign-in, restyle the brand, rebuild navigation, or load sample customers.

### Phase 0 — Protect existing data

- Replace the payments INSERT policy so a customer can insert only `status = pending`, `reviewed_by` null, and `reviewed_at` null, and only for their own `user_id`.
- Replace the customer UPDATE policy so they may set proof fields (`proof_path`, `method`, `reference`) while status is `pending` or `rejected`, and cannot change `status`, `amount`, `currency`, `reviewed_by`, or `reviewed_at`.
- Create buckets `payment-proofs` and `customer-documents` as private, and keep the existing path-prefix policies (first folder equals the user id). Add a staff read policy, which already exists in SQL for those names.
- Do not drop tables, policies that already work, or the signup trigger.

### Phase 1 — Make the current screens truthful

- Rebuild the admin home cards from the same queries as Operations. Remove the sample table.
- Render `FleetAvailability` on `/services/car-hire`.
- Save the contact form into `service_requests` for the signed-in user, or as a staff-only capture path if the visitor is anonymous (the current INSERT policy requires `auth.uid()`; an anonymous enquiry needs a narrow policy or a security-definer function, not a disabled RLS table).
- Point “Book this service” copy at the real action once Phase 2 exists. Until then, do not tell the visitor they will receive an invoice in the dashboard.

### Phase 2 — Close the booking and payment loop

Use `bookings`, `booking_services`, `airport_transfers`, and `payments`. Do not create a second booking table.

- Signed-in booking forms for apartment, vehicle, and airport pickup, writing one booking and one or more `booking_services` rows, plus an `airport_transfers` row when the service is a pickup. Amounts should be computed from catalogue rates (nightly or daily) inside a database function or a trusted server path, not taken from a hidden form field.
- A portal payments page at the URL the dashboard already uses. Upload proof into `payment-proofs/{userId}/...`, set `proof_path`, `method`, and `reference`, and leave status `pending` or move it to `under_review` only through a constrained update.
- A real `/admin/payments` screen that calls `useUpdatePayment`. On `approved`, set the related booking stage to `payment_verified` and notify the customer (a trigger is preferable so the client cannot skip it).
- A notifications page at `/portal/notifications` that lists rows and sets `is_read`.
- Add Notifications to the portal nav, or remove the badge code that looks for that title.
- Fix request notification URLs so they land on a page that exists.

### Phase 3 — Fill shells that already have data

Replace the placeholder body. Keep the sidebar labels, icons, and paths.

| Screen | Source already in the database |
| --- | --- |
| Requests (`/admin/requests` is in `moduleDetails` but not the sidebar) | `service_requests`, `useUpdateRequest` |
| Transfers | `airport_transfers`; advancing `stage` when a driver or vehicle is set |
| Customers | `profiles` joined to roles, bookings, and payments |
| Support | `conversations` and `messages`; staff reply as `sender_id = auth.uid()` |
| Notifications | `notifications` for staff users; mark read |
| Audit logs | `audit_logs` select, read only in the UI |

Do not invent KPI numbers on these pages.

### Phase 4 — Schema only where a table cannot hold the record

- Invoices and receipts, generated from approved payments and stored against the existing URL columns or new tables that reference `payments`.
- Employees and drivers, if free-text `driver_name` is no longer enough. Link assignments instead of deleting the text column while old rows still use it.
- Properties, construction projects, or loan files only if `service_requests.details` cannot store them.
- Regenerate `types.ts` from the live schema after any migration.
- Split `is_staff()` policies by role only after the workflows above are in daily use. A partial split that locks finance out of a screen they already use will block operations.

### Phase 5 — Later surfaces

Report export (PDF, Excel, CSV), card acquiring, the master calendar, and a CMS for news, gallery, FAQs, and testimonials. Leave Visa and Mastercard unwired until bank and mobile-money proof is reliable.

---

## 13. Rules for every later change

- Do not delete existing files, components, tables, or database records as part of “cleaning up” unused UI. Replace a placeholder body in place.
- Do not replace Supabase authentication or the designated super-admin protection.
- Do not change brand colours, the public header, or the admin and portal navigation structure except to add a destination that the interface already links to.
- Do not insert sample bookings, customers, or payments to make a dashboard look populated.
- Do not rebuild apartment management, vehicle management, Operations, Executive, or the bookings desk. Extend them.
- Prefer a database trigger for “when status changes, notify and write activity” so a new screen cannot forget it. `bookings_notify` and `service_requests_notify` are the pattern.
- Run a migration only when Phase 0 or Phase 4 requires it. Do not reshape working columns in the same migration as a new feature.
- After UI work, verify the changed flow in the browser: sign-in routing, the affected admin screen, and the customer screen that reads the same row.

---

## 14. Key files

| Concern | Path |
| --- | --- |
| Routes | `src/routes/**`, generated `src/routeTree.gen.ts` |
| Public copy | `src/data/services.ts`, `src/routes/index.tsx`, `src/routes/contact.tsx` |
| Live catalogue | `src/components/site/LiveApartments.tsx`, `src/components/site/FleetAvailability.tsx` |
| Auth routing | `src/routes/auth.tsx`, `src/routes/_authenticated/route.tsx`, `src/hooks/useAdmin.ts` |
| Portal data | `src/hooks/usePortal.ts`, `src/components/portal/nav.ts` |
| Admin data and unused payment/request mutations | `src/hooks/useAdminData.ts` |
| Bookings desk | `src/components/admin/BookingsDashboard.tsx` |
| Apartments and vehicles | `src/components/admin/ApartmentsDashboard.tsx`, `src/components/admin/VehicleDashboard.tsx`, `src/hooks/useFleet.ts` |
| Live dashboards | `src/components/admin/OperationsCenter.tsx`, `src/components/admin/ExecutiveDashboard.tsx` |
| False home dashboard | `src/routes/_authenticated/admin/index.tsx`, `kpis` in `src/components/admin/admin-config.ts` |
| Empty modules | `src/routes/_authenticated/admin/$module.tsx` |
| Audit helper | `src/lib/audit.ts` |
| Schema | `supabase/migrations/*.sql` |
| Stale types | `src/integrations/supabase/types.ts` |

There is no `supabase/functions` directory.

---

## 15. Document history

| Version | Date | Notes |
| --- | --- | --- |
| 1.0 | 16 December 2026 | Stage 1 source audit. No schema or application changes. |
