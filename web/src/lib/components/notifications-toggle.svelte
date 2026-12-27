<!-- @component the menu row that turns this browser's notifications on or off, with their state beside it and why they failed under it. -->
<script lang="ts">
  import Bell from "@lucide/svelte/icons/bell";
  import BellOff from "@lucide/svelte/icons/bell-off";
  import { getNotificationState } from "../notifications.svelte";
  import { menuHint, menuIcon, menuItem } from "./menu";

  const notifications = getNotificationState();
  const HINTS = {
    on: "On",
    off: "Off",
    blocked: "Blocked by browser",
  } as const;
</script>

{#if notifications.status !== "unsupported"}
  <button
    type="button"
    disabled={notifications.busy || notifications.status === "blocked"}
    onclick={() =>
      notifications.status === "on"
        ? notifications.disable()
        : notifications.enable()}
    title={notifications.status === "blocked"
      ? "Allow notifications for this site in the browser's settings"
      : undefined}
    aria-pressed={notifications.status === "on"}
    data-menu-row
    class={menuItem}
  >
    {#if notifications.status === "on"}
      <Bell class={menuIcon} aria-hidden="true" />
    {:else}
      <BellOff class={menuIcon} aria-hidden="true" />
    {/if}
    <span class="flex-1 min-w-0 truncate">Notifications</span>
    <span class={menuHint}>
      {notifications.busy ? "…" : HINTS[notifications.status]}
    </span>
  </button>
  {#if notifications.error}
    <p class="px-3 pb-1 text-xs text-text-secondary">
      {notifications.error}
    </p>
  {/if}
{/if}
