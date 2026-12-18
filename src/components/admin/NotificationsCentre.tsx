import { useMemo, useState } from "react";
import {
  Bell,
  Briefcase,
  CreditCard,
  Headphones,
  Megaphone,
  Package,
  Plane,
  Search,
  Users,
} from "lucide-react";
import { toast } from "sonner";
import { Button } from "@/components/ui/button";
import { AdminPageHeading, AdminPanel } from "@/components/admin/AdminUI";
import { useMyRoles } from "@/hooks/useAdmin";
import { useCurrentUser } from "@/hooks/usePortal";
import {
  useNotificationActions,
  useNotificationInbox,
  useNotificationPreferences,
} from "@/hooks/useNotificationsAdmin";
import { canBroadcastAnnouncements, canPublishAnnouncements } from "@/lib/access";
import {
  categoryLabel,
  formatNotificationWhen,
  LOCKED_CATEGORIES,
  NOTIFICATION_FILTERS,
  OPTIONAL_CATEGORIES,
  PAGE_SIZE,
  priorityLabel,
  type NotificationCard,
  type NotificationFilter,
} from "@/lib/notifications-admin";
import type { Database } from "@/integrations/supabase/types";
import { cn } from "@/lib/utils";

type Role = Database["public"]["Enums"]["app_role"];
type Department = Database["public"]["Enums"]["staff_department"];

const FIELD = "h-10 w-full rounded-md border border-input bg-background px-3 text-sm";
const DEPARTMENTS: { id: Department; label: string }[] = [
  { id: "administration", label: "Administration" },
  { id: "finance", label: "Finance" },
  { id: "operations", label: "Operations" },
  { id: "support", label: "Support" },
  { id: "housekeeping", label: "Housekeeping" },
];
const GROUP_ROLES: { id: Role; label: string; departments: Department[] }[] = [
  {
    id: "manager",
    label: "Managers",
    departments: ["finance", "operations", "support", "housekeeping"],
  },
  { id: "finance", label: "Finance", departments: ["finance"] },
  { id: "operations", label: "Operations", departments: ["operations"] },
  { id: "support", label: "Support", departments: ["support"] },
  { id: "driver", label: "Drivers", departments: ["operations"] },
  { id: "housekeeping", label: "Housekeeping", departments: ["housekeeping"] },
];

const ICONS = {
  booking: Briefcase,
  transfer: Plane,
  cargo: Package,
  payment: CreditCard,
  support: Headphones,
  employee: Users,
  announcement: Megaphone,
} as const;

function announcementId(row: NotificationCard) {
  if (row.kind !== "announcement" || !row.event_key?.startsWith("announcement:")) return null;
  return row.event_key.slice("announcement:".length);
}

export function NotificationsCentre() {
  const { data: user } = useCurrentUser();
  const access = useMyRoles();
  const [filter, setFilter] = useState<NotificationFilter>("all");
  const [search, setSearch] = useState("");
  const [page, setPage] = useState(0);
  const inbox = useNotificationInbox(user?.id, filter, search, page);
  const preferences = useNotificationPreferences(user?.id);
  const actions = useNotificationActions(user?.id);
  const broadcaster = canBroadcastAnnouncements(access.roles);
  const publisher = canPublishAnnouncements(access.roles);
  const ownDepartment = (access.department as Department | null) ?? null;
  const groups = useMemo(
    () =>
      GROUP_ROLES.filter(
        (role) => broadcaster || (ownDepartment && role.departments.includes(ownDepartment)),
      ),
    [broadcaster, ownDepartment],
  );
  const total = inbox.data?.total ?? 0;
  const pages = Math.max(1, Math.ceil(total / PAGE_SIZE));
  const disabled = preferences.data?.filter((row) => !row.enabled).map((row) => row.category) ?? [];

  return (
    <div className="space-y-6">
      <AdminPageHeading
        eyebrow="Administration"
        title="Notification Centre"
        description="Alerts for your account, from the work you are responsible for."
        action={
          <Button
            type="button"
            variant="outline"
            disabled={actions.markAll.isPending || total === 0}
            onClick={() => actions.markAll.mutate()}
          >
            Mark all as read
          </Button>
        }
      />

      <AdminPanel>
        <div className="flex flex-col gap-3 lg:flex-row lg:items-center">
          <label className="relative min-w-0 flex-1">
            <span className="sr-only">Search notifications</span>
            <Search className="pointer-events-none absolute left-3 top-2.5 size-4 text-muted-foreground" />
            <input
              className={cn(FIELD, "pl-9")}
              value={search}
              placeholder="Search title, reference or message"
              onChange={(event) => {
                setSearch(event.target.value);
                setPage(0);
              }}
            />
          </label>
          <label className="lg:w-64">
            <span className="sr-only">Filter notifications</span>
            <select
              className={FIELD}
              value={filter}
              onChange={(event) => {
                setFilter(event.target.value as NotificationFilter);
                setPage(0);
              }}
            >
              {NOTIFICATION_FILTERS.map((item) => (
                <option key={item.id} value={item.id}>
                  {item.label}
                </option>
              ))}
            </select>
          </label>
        </div>

        <div className="mt-4">
          {inbox.isLoading ? (
            <p className="py-10 text-sm text-muted-foreground">Loading notifications…</p>
          ) : inbox.isError ? (
            <p className="py-10 text-sm text-destructive">Notifications could not be loaded.</p>
          ) : (inbox.data?.rows.length ?? 0) === 0 ? (
            <div className="flex flex-col items-center py-12 text-center">
              <span className="grid size-12 place-items-center rounded-lg bg-[#FED320] text-[#020202]">
                <Bell className="size-5" />
              </span>
              <p className="mt-3 font-semibold">No notifications in this view</p>
              <p className="mt-1 text-sm text-muted-foreground">
                New alerts appear here as soon as they are sent.
              </p>
            </div>
          ) : (
            <ul className="space-y-3">
              {inbox.data?.rows.map((row) => {
                const Icon = ICONS[row.category as keyof typeof ICONS] ?? Bell;
                const noticeId = announcementId(row);
                return (
                  <li
                    key={row.id}
                    className={cn(
                      "rounded-lg border bg-card p-3 sm:p-4",
                      row.is_read ? "border-border" : "border-[#FED320]",
                    )}
                  >
                    <div className="flex gap-3">
                      <span className="grid size-10 shrink-0 place-items-center rounded-md bg-[#020202] text-[#FED320]">
                        <Icon className="size-4" />
                      </span>
                      <div className="min-w-0 flex-1">
                        <div className="flex flex-wrap items-center gap-2">
                          {!row.is_read && (
                            <span
                              className="size-2 rounded-full bg-[#FED320]"
                              aria-label="Unread"
                            />
                          )}
                          <p className="font-semibold">{row.title}</p>
                          <span className="rounded-full border px-2 py-0.5 text-[10px] font-semibold uppercase tracking-wide">
                            {priorityLabel(row.priority)}
                          </span>
                        </div>
                        {row.description && (
                          <p className="mt-1 text-sm text-muted-foreground">{row.description}</p>
                        )}
                        <p className="mt-2 text-xs text-muted-foreground">
                          {categoryLabel(row.category)}
                          {row.reference ? ` · ${row.reference}` : ""} ·{" "}
                          {formatNotificationWhen(row.created_at)} Lusaka
                        </p>
                        <div className="mt-3 flex flex-wrap gap-2">
                          {row.action_url && (
                            <Button asChild size="sm" variant="outline">
                              <a href={row.action_url}>Open record</a>
                            </Button>
                          )}
                          {!row.is_read && (
                            <Button
                              size="sm"
                              variant="ghost"
                              onClick={() => actions.markRead.mutate(row.id)}
                            >
                              Mark as read
                            </Button>
                          )}
                          <Button
                            size="sm"
                            variant="ghost"
                            onClick={() => actions.dismiss.mutate(row.id)}
                          >
                            Dismiss
                          </Button>
                          {noticeId && row.created_by === user?.id && (
                            <Button
                              size="sm"
                              variant="ghost"
                              onClick={() => actions.deactivate.mutate(noticeId)}
                            >
                              Deactivate
                            </Button>
                          )}
                        </div>
                      </div>
                    </div>
                  </li>
                );
              })}
            </ul>
          )}
        </div>

        <div className="mt-4 flex items-center justify-between gap-3">
          <p className="text-xs text-muted-foreground">
            {total === 0
              ? "0"
              : `${page * PAGE_SIZE + 1}–${Math.min(total, (page + 1) * PAGE_SIZE)}`}{" "}
            of {total}
          </p>
          <div className="flex gap-2">
            <Button
              type="button"
              size="sm"
              variant="outline"
              disabled={page === 0}
              onClick={() => setPage((value) => value - 1)}
            >
              Previous
            </Button>
            <Button
              type="button"
              size="sm"
              variant="outline"
              disabled={page + 1 >= pages}
              onClick={() => setPage((value) => value + 1)}
            >
              Next
            </Button>
          </div>
        </div>
      </AdminPanel>

      <div className="grid gap-6 xl:grid-cols-2">
        <AdminPanel>
          <h2 className="font-display text-lg font-bold">Notification preferences</h2>
          <p className="mt-1 text-sm text-muted-foreground">
            Payment and employment notices stay on. Other categories can be quieted.
          </p>
          <ul className="mt-4 space-y-2">
            {LOCKED_CATEGORIES.map((item) => (
              <li
                key={item.id}
                className="flex items-center justify-between rounded-md border px-3 py-2 text-sm"
              >
                <span>{item.label}</span>
                <span className="text-xs font-semibold text-muted-foreground">Always on</span>
              </li>
            ))}
            {OPTIONAL_CATEGORIES.map((item) => {
              const enabled = !disabled.includes(item.id);
              return (
                <li
                  key={item.id}
                  className="flex items-center justify-between rounded-md border px-3 py-2 text-sm"
                >
                  <span>{item.label}</span>
                  <button
                    type="button"
                    className={cn(
                      "h-8 rounded-md px-3 text-xs font-semibold",
                      enabled ? "bg-[#FED320] text-[#020202]" : "bg-muted text-muted-foreground",
                    )}
                    onClick={() =>
                      actions.preference.mutate({ category: item.id, enabled: !enabled })
                    }
                  >
                    {enabled ? "On" : "Off"}
                  </button>
                </li>
              );
            })}
          </ul>
        </AdminPanel>

        {publisher ? (
          <AnnouncementForm
            broadcaster={broadcaster}
            department={ownDepartment}
            groups={groups}
            pending={actions.publish.isPending}
            onSubmit={(input) => actions.publish.mutateAsync(input)}
          />
        ) : (
          <AdminPanel>
            <h2 className="font-display text-lg font-bold">Announcements</h2>
            <p className="mt-2 text-sm text-muted-foreground">
              Announcements are sent by administrators and department managers.
            </p>
          </AdminPanel>
        )}
      </div>
    </div>
  );
}

function AnnouncementForm({
  broadcaster,
  department,
  groups,
  pending,
  onSubmit,
}: {
  broadcaster: boolean;
  department: Department | null;
  groups: { id: Role; label: string }[];
  pending: boolean;
  onSubmit: (input: {
    title: string;
    message: string;
    priority: string;
    department: Department | null;
    roles: Role[];
    allApproved: boolean;
    expiresAt: string | null;
  }) => Promise<unknown>;
}) {
  const [title, setTitle] = useState("");
  const [message, setMessage] = useState("");
  const [priority, setPriority] = useState("normal");
  const [target, setTarget] = useState<Department | "">(department ?? "");
  const [roles, setRoles] = useState<Role[]>([]);
  const [everyone, setEveryone] = useState(false);
  const [expires, setExpires] = useState("");

  return (
    <AdminPanel>
      <h2 className="font-display text-lg font-bold">Send an announcement</h2>
      <form
        className="mt-4 space-y-3"
        onSubmit={(event) => {
          event.preventDefault();
          if (!broadcaster && !department) {
            toast.error("Your department is not available yet.");
            return;
          }
          void onSubmit({
            title,
            message,
            priority,
            department: everyone ? null : (broadcaster ? target : department) || null,
            roles: everyone ? [] : roles,
            allApproved: everyone,
            expiresAt: expires ? `${expires}T23:59:00+02:00` : null,
          })
            .then(() => {
              setTitle("");
              setMessage("");
              setRoles([]);
              setExpires("");
            })
            .catch(() => undefined);
        }}
      >
        <input
          className={FIELD}
          value={title}
          placeholder="Title"
          onChange={(event) => setTitle(event.target.value)}
          required
        />
        <textarea
          className="min-h-24 w-full rounded-md border border-input bg-background px-3 py-2 text-sm"
          value={message}
          placeholder="Message"
          onChange={(event) => setMessage(event.target.value)}
          required
        />
        <div className="grid gap-3 sm:grid-cols-2">
          <select
            className={FIELD}
            value={priority}
            aria-label="Priority"
            onChange={(event) => setPriority(event.target.value)}
          >
            <option value="low">Low</option>
            <option value="normal">Normal</option>
            <option value="high">High</option>
            <option value="urgent">Urgent</option>
          </select>
          <input
            className={FIELD}
            type="date"
            aria-label="Expiry date"
            value={expires}
            onChange={(event) => setExpires(event.target.value)}
          />
        </div>
        {broadcaster ? (
          <label className="flex items-center gap-2 text-sm">
            <input
              type="checkbox"
              checked={everyone}
              onChange={(event) => setEveryone(event.target.checked)}
            />
            All approved employees
          </label>
        ) : null}
        {!everyone && (
          <select
            className={FIELD}
            aria-label="Department"
            value={broadcaster ? target : (department ?? "")}
            disabled={!broadcaster}
            onChange={(event) => setTarget(event.target.value as Department)}
          >
            <option value="">Choose a department</option>
            {DEPARTMENTS.filter((item) => broadcaster || item.id === department).map((item) => (
              <option key={item.id} value={item.id}>
                {item.label}
              </option>
            ))}
          </select>
        )}
        {!everyone && groups.length > 0 && (
          <fieldset className="space-y-1">
            <legend className="text-xs font-semibold uppercase tracking-wide text-muted-foreground">
              Limit to a group
            </legend>
            {groups.map((role) => (
              <label key={role.id} className="flex items-center gap-2 text-sm">
                <input
                  type="checkbox"
                  checked={roles.includes(role.id)}
                  onChange={(event) =>
                    setRoles((current) =>
                      event.target.checked
                        ? [...current, role.id]
                        : current.filter((item) => item !== role.id),
                    )
                  }
                />
                {role.label}
              </label>
            ))}
          </fieldset>
        )}
        <Button type="submit" disabled={pending}>
          Publish announcement
        </Button>
      </form>
    </AdminPanel>
  );
}
