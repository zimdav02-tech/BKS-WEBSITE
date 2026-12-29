import { createFileRoute, redirect } from "@tanstack/react-router";

export const Route = createFileRoute("/_authenticated/portal/employment")({
  ssr: false,
  beforeLoad: () => {
    throw redirect({ to: "/portal" });
  },
  component: () => null,
});
