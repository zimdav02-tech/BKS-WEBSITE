# BKS Investment Group — Role Access Audit

**Document type:** Technical reference (Stage 2.5.1)  
**Product:** BKS Enterprise Core (customer portal, public site, and admin console)  
**Repository state reviewed:** application source and `supabase/migrations`, including `20261216160000_customer_booking_submit.sql`  
**Audit date:** 16 December 2026 (Africa/Lusaka)  
**Status of this document:** Audit only. No application files, authentication, roles, database functions, RLS policies, or records were changed in order to produce the findings. This file is the downloadable copy of those findings.  
**Live data:** Production role assignments were not counted. The matrices describe what the policies allow, not which people currently hold each role. This audit did not apply migrations and did not confirm whether `20261216160000_customer_booking_submit.sql` has been run on the live database.

Wait for approval before any permission change.

---

## 1. Existing roles

`public.app_role` contains exactly these values:

`super_admin`, `admin`, `manager`, `driver`, `housekeeping`, `support`, `finance`, `operations`, `customer`.

The database names match the department labels in the brief. A person can hold more than one row in `user_roles` (unique on `user_id, role`). Signup grants `customer`. The designated Super Admin account receives `super_admin`. `protect_super_admin_role()` blocks update or delete of that account’s `super_admin` row. A different `super_admin` row is not covered by that protection.

Postgres itself has the Supabase roles `anon`, `authenticated`, and `service_role`. There is no database role per department.

### 1.1 Helpers

| Function | What it returns |
| --- | --- |
| `has_role(user_id, app_role)` | True when that user has that exact role. |
| `is_super_admin(user_id)` | True when the user has `super_admin`. |
| `is_staff(user_id)` | True for `super_admin`, `admin`, `manager`, `support`, `finance`, or `operations`. |

`is_staff()` is false for `driver`, `housekeeping`, and `customer`.

`src/hooks/useAdmin.ts` copies the same six names into `STAFF_ROLES`. The admin route sends anyone in that list to `/admin` and everyone else to `/portal`. `isSuperAdmin` changes the role label on screen. It does not hide actions.

The sidebar in `src/components/admin/admin-config.ts` is one list for every staff role. Bookings, payments, apartments, vehicles, the executive dashboard, and the placeholder screens (employees, settings, CMS, reports, logistics) are not filtered by role.

`has_role()` and `is_super_admin()` are used for profile edits (`Admins manage profiles`), profile deletion (`Super admin deletes profiles`), and role management (`Super admin manages roles`). Almost every other privileged policy calls `is_staff()`.

---

## 2. Current role-permission matrix

**All** means every row. **Own** means the signed-in user’s rows. **Catalogue** means the public apartment and vehicle listing. **No table** means every staff role can open the admin screen, and there is no table behind it.

| Capability | Super Admin | Admin | Manager | Finance | Operations | Support | Driver | Housekeeping | Customer |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Admin console | Yes | Yes | Yes | Yes | Yes | Yes | No | No | No |
| View bookings | All | All | All | All | All | All | No | No | Own |
| Manage bookings | All | All | All | All | All | All | No | No | Create own |
| Approve, cancel, delete bookings | Yes | Yes | Yes | Yes | Yes | Yes | No | No | See §2.1 |
| View customer profiles | All | All | All | All | All | All | Own | Own | Own |
| Edit customer profiles | All | All | Own | Own | Own | Own | Own | Own | Own |
| Delete profiles | Yes | No | No | No | No | No | No | No | No |
| View payments | All | All | All | All | All | All | No | No | Own |
| Verify or reject payments | Yes | Yes | Yes | Yes | Yes | Yes | No | No | See §2.1 |
| Financial reports | Yes | Yes | Yes | Yes | Yes | Yes | No | No | No |
| Manage apartments | Yes | Yes | Yes | Yes | Yes | Yes | Catalogue | Catalogue | Catalogue |
| Manage vehicles | Yes | Yes | Yes | Yes | Yes | Yes | Catalogue | Catalogue | Catalogue |
| Airport transfers | All | All | All | All | All | All | No | No | Read own |
| Cargo and logistics requests | Yes | Yes | Yes | Yes | Yes | Yes | No | No | Own |
| Support conversations | All | All | All | All | All | All | No | No | Own |
| Send messages | All threads | All threads | All threads | All threads | All threads | All threads | No | No | Own thread |
| Employee records | No table | No table | No table | No table | No table | No table | No table | No table | No table |
| Manage user roles | Yes | Read all | Read all | Read all | Read all | Read all | Own | Own | Own |
| Read audit logs | Yes | Yes | Yes | Yes | Yes | Yes | No | No | No |
| Write an audit row | Yes | Yes | Yes | Yes | Yes | Yes | Yes | Yes | Yes |
| System settings | No table | No table | No table | No table | No table | No table | No table | No table | No table |

### 2.1 Customer write exceptions

`Users create own bookings` checks only `user_id`. On a database where `20261216160000_customer_booking_submit.sql` has not run, that insert can name status `approved` and any total. After that migration runs, triggers force a non-staff insert to `pending` / `submitted`, currency `ZMW`, and a catalogue total. Staff inserts skip those triggers.

`Users create own payments` checks only `user_id`. `Users upload own proof` allows the update while status is `pending` or `rejected`, and the new row only has to keep the same `user_id`. A customer can change `pending` to `approved`. The portal reads payments. It does not submit them. The policy still accepts the write from the customer’s own session.

Customers are isolated from each other’s bookings, payments, transfers, documents, conversations, messages, reviews, notifications, activity, and service requests. Staff can read all of those.

Apartments, vehicles, blackouts, and apartment and vehicle images are readable without a sign-in, including rates and blackout reasons.

---

## 3. Security vulnerabilities and excessive permissions

1. **Support has full financial access.** `Staff manage payments` is `FOR ALL` with `is_staff()`. Support can view, approve, reject, and delete every payment, and can open the executive figures because those screens use the same staff gate.
2. **Finance can delete bookings.** `Staff delete bookings` uses `is_staff()`. Finance, Support, Operations, and Manager can delete bookings, apartments, vehicles, transfers, and service requests.
3. **Operational roles are identical.** Manager, Finance, Operations, and Support are the same boolean. `notify_staff()` uses that same list. Driver and Housekeeping are omitted from both.
4. **Customers can set payment status.** Described in §2.1. This is the clearest unauthorised write.
5. **Message bodies are editable by any participant.** `Participants update messages` checks conversation membership, not `sender_id`. A customer can edit a staff message in their own thread. Any staff role can edit a message in any thread.
6. **Audit rows can be inserted by any signed-in user.** `Authenticated write audit logs` requires `actor_id` to be the signed-in user. `audit_logs_immutable()` is defined and revoked from clients, and no trigger calls it. Clients have `SELECT` and `INSERT` only, so they cannot update or delete those rows. `log_row_audit()` still writes a real trail for bookings, payments, transfers, and service requests.
7. **The admin interface does not add a second layer.** The console, every sidebar item, booking approve and cancel, and payment status changes are available to every `isStaff` user. Hiding a menu item would leave the table policies unchanged.
8. **Profile deletion and role grants are the narrow exceptions.** Only `is_super_admin()` can delete a profile or change `user_roles`. Admin and Super Admin can update other people’s profiles. Manager, Finance, Operations, and Support can update only their own profile.

---

## 4. Missing role-specific access

Driver has no policy on `airport_transfers` or on vehicles beyond the public catalogue. Housekeeping has no policy on apartment readiness, blackouts, or assigned stays. Both land in the customer portal, and they only see rows where `user_id` is themselves.

There is no employee table, no settings table, and no CMS table. Those admin screens cannot enforce a permission. Cargo and logistics are rows in `service_requests`, and every staff role can update and delete them.

Finance cannot be given payments without also receiving booking deletion, because both checks are `is_staff()`. Support cannot be given conversations without also receiving payments and deletes.

---

## 5. Recommended permission matrix

Least privilege for the same nine roles. Super Admin keeps full control, role grants, and the existing protection against removal or demotion of the designated account. Deleting a booking stays with Super Admin. Payment decisions stay with Finance, Admin, and Super Admin. This is a proposal. Nothing in this section has been applied.

| Capability | Super Admin | Admin | Manager | Finance | Operations | Support | Driver | Housekeeping | Customer |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Admin console | Yes | Yes | Yes | Yes | Yes | Yes | Own tasks | Own tasks | No |
| View bookings | All | All | All | Read | All | Read | Assigned | Assigned stay | Own |
| Manage bookings | All | All | All | No | All | Notes only | No | Ready state | Create own |
| Approve or cancel bookings | Yes | Yes | Yes | No | Yes | No | No | No | No |
| Delete bookings | Yes | No | No | No | No | No | No | No | No |
| View customer profiles | All | All | All | Billing fields | Trip fields | Support fields | Pickup only | Stay only | Own |
| Edit or delete profiles | Yes | Edit | No | No | No | No | No | No | Edit own |
| View payments | All | All | Read | All | No | No | No | No | Own |
| Verify or reject payments | Yes | Yes | No | Yes | No | No | No | No | No |
| Financial reports | Yes | Yes | Summary | Yes | No | No | No | No | No |
| Manage apartments | Yes | Yes | Yes | No | Yes | No | No | Assigned | No |
| Manage vehicles | Yes | Yes | Yes | No | Yes | No | Assigned | No | No |
| Airport transfers | Yes | Yes | Yes | No | Yes | Read | Assigned | No | Read own |
| Cargo and logistics | Yes | Yes | Yes | No | Yes | Read | No | No | Own request |
| Support conversations | Yes | Yes | Read | No | Read | Yes | No | No | Own |
| Employee records | Yes | Yes | Read | No | Shifts | No | Own | Own | No |
| Manage user roles | Yes | No | No | No | No | No | No | No | No |
| Audit logs | Read | Read | No | Finance rows | No | No | No | No | No |
| System settings | Yes | Yes | No | No | No | No | No | No | No |

Customer booking status and payment status must be forced by the database. The client must not be able to send `approved`.

---

## 6. Functions and policies that need attention

Leave these as they are until a reviewed replacement exists:

- `protect_super_admin_role()`
- `protect_super_admin_profile()`
- `ensure_designated_super_admin()`
- `grant_designated_super_admin()`
- `Super admin manages roles`
- `Super admin deletes profiles`
- `Admins manage profiles`

| Object | What to change later |
| --- | --- |
| `is_staff()` | Replace each policy that calls it. Leave the function in place until that is done. |
| `has_role()`, `is_super_admin()` | Use these for the narrower checks. They already exist. |
| `Users create own payments` | Allow status `pending` only. |
| `Users upload own proof` | Allow proof fields only. Block status, amount, and booking changes. |
| `Staff manage payments` | Limit verify, reject, and delete to `finance`, `admin`, and `super_admin`. |
| `Staff delete bookings` | Limit delete to `super_admin`. |
| `Staff update bookings` | Split approve and cancel (`manager`, `operations`, `admin`, `super_admin`) from read-only finance and support. |
| `Staff manage apartments`, `Staff manage vehicles`, `Staff manage transfers`, `Staff manage vehicle maintenance`, `Staff manage blackouts` | Split read, assign, and delete. Add driver and housekeeping policies for assigned rows only. |
| `Staff manage requests`, `Staff delete requests` | Give cargo updates to operations. Remove support and finance delete. |
| `Participants update messages` | Allow a read receipt. Block edits of another sender’s body. |
| `Authenticated write audit logs` | Stop client inserts. Keep `log_row_audit()` on bookings, payments, transfers, and service requests. |
| `Staff read audit logs` | Limit to Super Admin, Admin, and finance rows for Finance. |
| `Staff manage notifications` | Keep staff notification delivery. Stop a support user writing another user’s notification for an unrelated event. |
| `Users read own roles`, `Staff read all roles` | Own-role reads stay separate from the staff read, so a helper failure cannot hide a user’s own role. |

`quote_customer_booking` and `submit_customer_booking` do not grant role management. Once the booking migration has run, non-staff booking inserts are forced to pending with a catalogue total.

### 6.1 Where access is decided today

| Place | Decision |
| --- | --- |
| `handle_new_user` | Grants `customer`, or `super_admin` for the designated account. |
| `protect_super_admin_role` | Blocks update and delete of the designated account’s `super_admin` row, and blocks other users from inserting `super_admin`. |
| `protect_super_admin_profile` | Blocks delete of that profile, and blocks another user from changing its status or email. |
| `/_authenticated/admin` `beforeLoad` | Loads `loadMyStaffAccess()` and redirects non-staff to `/portal`. |
| `destinationForAccess()` | Staff go to `/admin`. Everyone else goes to `/portal`. |
| `AdminShell` | Bounces a non-staff session to the portal. Shows the first role, or “Super Administrator”. |
| `BookingsDashboard`, `OperationsCenter`, `ExecutiveDashboard`, `ApartmentsDashboard` | Read `useMyRoles()` for a label. Actions are shared. |
| `PortalShell` | Shows an Admin link when `isStaff` is true. |
| `notify_staff()` | Inserts notifications for the six `is_staff()` roles. Driver and Housekeeping are excluded. |

---

## 7. Recommended implementation order

1. Close the customer payment-status hole (`Users create own payments`, `Users upload own proof`).
2. Confirm `20261216160000_customer_booking_submit.sql` has run, so customer bookings cannot be inserted as approved.
3. Remove `DELETE` from the broad staff policies for bookings, payments, apartments, vehicles, transfers, and service requests.
4. Add driver and housekeeping read and update policies for assigned work before narrowing operations.
5. Split payment verification to Finance, Admin, and Super Admin.
6. Split booking approval to Manager, Operations, Admin, and Super Admin.
7. Restrict audit inserts and message-body edits.
8. Only then hide the matching admin navigation items. The database check has to exist first.

---

## 8. Risks to existing functionality

Many accounts hold `customer` plus a staff role, because signup grants `customer` and a later grant adds staff. A policy written as “deny customers” would lock those people out of staff work.

`is_staff()` is the gate for the console, the data hooks, notifications, and almost every privileged policy. Changing that function, or the `STAFF_ROLES` list, before the replacement policies exist will drop Manager, Finance, Operations, or Support out of the admin console.

Security-definer functions (`notify_staff`, `log_row_audit`, availability helpers, and the booking submit function) bypass row policies. A new role check has to be inside those functions as well, or they will keep the old behaviour.

The designated Super Admin protection covers one account. A change to `protect_super_admin_role()` can remove the last full administrator, or can allow that account to be demoted.

Replacing a working `is_staff()` policy with a role list that omits someone who already uses the console will look like a data outage. Add the narrower policies and prove them against a copy of `user_roles` before dropping the old ones.

---

## 9. Files produced

| File | Use |
| --- | --- |
| `docs/BKS-role-access-audit-2026-12-16.md` | Source text for review in the repository. |
| `docs/BKS-role-access-audit-2026-12-16.html` | Printable page. |
| `docs/BKS-role-access-audit-2026-12-16.pdf` | Downloadable reference. |

No other files were changed.
