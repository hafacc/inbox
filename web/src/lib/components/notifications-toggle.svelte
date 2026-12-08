<!-- @component The row that turns this browser's notifications on or off, with their state beside it and why they failed under it. -->
<script lang="ts">
  import Bell from "@lucide/svelte/icons/bell";
  import BellOff from "@lucide/svelte/icons/bell-off";
  import { getNotificationState } from "../notifications.svelte";

  /** Its height and inset, as the menu or sheet holding it has its rows. */
  let { class: rowClass = "" }: { class?: string } = $props();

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
    aria-pressed={notifications.status === "on"}
    onclick={() =>
      notifications.status === "on"
        ? notifications.disable()
        : notifications.enable()}
    title={notifications.status === "blocked"
      ? "Allow notifications for this site in the browser's settings"
      : undefined}
    class={[
      "w-full flex items-center rounded-full text-sm text-text hover:bg-surface-hover disabled:hover:bg-transparent transition-colors",
      rowClass,
    ]}
  >
    {#if notifications.status === "on"}
      <Bell class="w-4 h-4 text-text-secondary" aria-hidden="true" />
    {:else}
      <BellOff class="w-4 h-4 text-text-secondary" aria-hidden="true" />
    {/if}
    <span class="flex-1 text-left">Notifications</span>
    <span class="text-xs text-text-secondary">
      {notifications.busy ? "…" : HINTS[notifications.status]}
    </span>
  </button>
  {#if notifications.error}
    <p class="px-2.5 text-xs text-text-secondary">
      {notifications.error}
    </p>
  {/if}
{/if}
