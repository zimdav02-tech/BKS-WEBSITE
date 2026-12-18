import assert from "node:assert/strict";
import test from "node:test";
import {
  categoryForFilter,
  formatNotificationWhen,
  importantPriority,
  matchesNotificationSearch,
  notificationVisible,
  pageOf,
  type NotificationCard,
} from "../src/lib/notifications-admin.ts";

const row = (patch: Partial<NotificationCard> = {}): NotificationCard => ({
  id: "1",
  title: "Payment submitted",
  description: "PAYREF has been submitted and is waiting for verification.",
  category: "payment",
  priority: "high",
  reference: "PAYREF",
  action_url: "/portal/bookings",
  is_read: false,
  kind: "event",
  created_at: "2026-12-18T08:30:00.000Z",
  expires_at: null,
  created_by: null,
  event_key: null,
  ...patch,
});

test("filters map to a category or a read state", () => {
  assert.equal(categoryForFilter("all"), null);
  assert.equal(categoryForFilter("unread"), null);
  assert.equal(categoryForFilter("payment"), "payment");
  assert.equal(categoryForFilter("announcement"), "announcement");
});

test("search matches the reference without treating a pending payment as approved", () => {
  const pending = row();
  assert.equal(matchesNotificationSearch(pending, "payref"), true);
  assert.equal(pending.title.includes("approved"), false);
  assert.equal(pending.description?.includes("250"), false);
  assert.equal(notificationVisible(pending, "payment", "missing"), false);
  assert.equal(notificationVisible(pending, "unread", "PAYREF"), true);
  assert.equal(notificationVisible({ ...pending, is_read: true }, "unread", ""), false);
});

test("expired announcements stay out of the inbox", () => {
  const expired = row({
    category: "announcement",
    kind: "announcement",
    expires_at: "2026-12-01T00:00:00.000Z",
  });
  assert.equal(
    notificationVisible(expired, "announcement", "", Date.parse("2026-12-18T10:00:00.000Z")),
    false,
  );
});

test("pagination and Lusaka time", () => {
  assert.deepEqual(pageOf([1, 2, 3, 4, 5], 0, 2), [1, 2]);
  assert.deepEqual(pageOf([1, 2, 3, 4, 5], 2, 2), [5]);
  assert.match(formatNotificationWhen("2026-12-18T08:30:00.000Z"), /18 Dec 2026/);
  assert.match(formatNotificationWhen("2026-12-18T08:30:00.000Z"), /10:30/);
  assert.equal(importantPriority("high"), true);
  assert.equal(importantPriority("normal"), false);
});
