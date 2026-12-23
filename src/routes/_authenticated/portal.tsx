import { createFileRoute } from "@tanstack/react-router";
import { PortalShell } from "@/components/portal/PortalShell";

export const Route = createFileRoute("/_authenticated/portal")({
  ssr: false,
  component: PortalShell,
});
