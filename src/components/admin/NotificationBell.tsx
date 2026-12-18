import { Link } from "@tanstack/react-router";
import { Bell } from "lucide-react";
import { Button } from "@/components/ui/button";
import { Popover, PopoverContent, PopoverTrigger } from "@/components/ui/popover";
import { useCurrentUser } from "@/hooks/usePortal";
import {
  useNotificationActions,
  useNotificationRealtime,
  useUnreadNotifications,
} from "@/hooks/useNotificationsAdmin";
import { categoryLabel, formatNotificationWhen } from "@/lib/notifications-admin";

export function NotificationBell() {
  const { data: user } = useCurrentUser();
  const unread = useUnreadNotifications(user?.id);
  const actions = useNotificationActions(user?.id);
  useNotificationRealtime(user?.id);
  const total = unread.data?.total ?? 0;
  const rows = unread.data?.rows ?? [];

  return (
    <Popover>
      <PopoverTrigger asChild>
        <Button variant="ghost" size="icon" className="relative size-11" aria-label="Notifications">
          <Bell />
          {total > 0 && (
            <span className="absolute right-1 top-1 grid min-w-4 place-items-center rounded-full bg-[#FED320] px-1 text-[10px] font-bold text-[#020202]">
              {total > 9 ? "9+" : total}
            </span>
          )}
        </Button>
      </PopoverTrigger>
      <PopoverContent align="end" className="w-[min(22rem,calc(100vw-1.5rem))] p-0">
        <div className="flex items-center justify-between border-b px-3 py-2">
          <p className="text-sm font-semibold">Unread</p>
          <Button
            type="button"
            variant="ghost"
            size="sm"
            className="h-8"
            disabled={total === 0 || actions.markAll.isPending}
            onClick={() => actions.markAll.mutate()}
          >
            Mark all read
          </Button>
        </div>
        {unread.isLoading ? (
          <p className="px-3 py-6 text-sm text-muted-foreground">Loading notifications…</p>
        ) : unread.isError ? (
          <p className="px-3 py-6 text-sm text-destructive">Notifications could not be loaded.</p>
        ) : rows.length === 0 ? (
          <p className="px-3 py-6 text-sm text-muted-foreground">You are up to date.</p>
        ) : (
          <ul className="max-h-80 overflow-y-auto">
            {rows.map((row) => (
              <li key={row.id} className="border-b px-3 py-2 last:border-b-0">
                <button
                  type="button"
                  className="w-full text-left"
                  onClick={() => actions.markRead.mutate(row.id)}
                >
                  <p className="text-sm font-semibold">{row.title}</p>
                  <p className="line-clamp-2 text-xs text-muted-foreground">{row.description}</p>
                  <p className="mt-1 text-[10px] uppercase tracking-wide text-muted-foreground">
                    {categoryLabel(row.category)} · {formatNotificationWhen(row.created_at)}
                  </p>
                </button>
              </li>
            ))}
          </ul>
        )}
        <div className="border-t p-2">
          <Button asChild variant="ghost" size="sm" className="w-full">
            <Link to="/admin/$module" params={{ module: "notifications" }}>
              Open notification centre
            </Link>
          </Button>
        </div>
      </PopoverContent>
    </Popover>
  );
}
