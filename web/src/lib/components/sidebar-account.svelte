<!-- @component Sidebar footer: the account, opening a menu with the theme, Settings, notifications and Sign out. -->
<script lang="ts">
  import LogOut from "@lucide/svelte/icons/log-out";
  import Settings from "@lucide/svelte/icons/settings";
  import { addressNoticeText } from "../address/address-model";
  import { getComposeHub } from "../compose/compose-hub.svelte";
  import { getMailState } from "../mail-state.svelte";
  import Avatar from "./avatar.svelte";
  import IndicatorDot from "./indicator-dot.svelte";
  import {
    menuDivider,
    menuHeading,
    menuIcon,
    menuItem,
    menuPanel,
    moveMenuFocus,
  } from "./menu";
  import { closeMenu } from "./menu-motion";
  import NotificationsToggle from "./notifications-toggle.svelte";
  import { popover } from "./popover";
  import ThemeSegmented from "./theme-segmented.svelte";

  let {
    onSignOut,
    onSettings,
  }: { onSignOut: () => void; onSettings: () => void } = $props();

  const mail = getMailState();
  const person = $derived({ name: "", email: mail.email });
  const hub = getComposeHub();
  const addressTrouble = $derived(
    addressNoticeText(hub.settings.addressSetup, mail.now),
  );
  let open = $state(false);
  let root: HTMLDivElement;
  let menu = $state<HTMLDivElement>();

  // A collapsed sidebar shrinks back when the pointer leaves it; close with it.
  $effect(() => {
    if (!open) return;
    const sidebar = root.closest("aside");
    function onLeave() {
      if (sidebar?.dataset.collapsed === "true") open = false;
    }
    sidebar?.addEventListener("mouseleave", onLeave);
    return () => sidebar?.removeEventListener("mouseleave", onLeave);
  });

  // sets the menu 8px above the account button, its left edge on the button's.
  function placeAbove(element: HTMLElement): void {
    const button = root.getBoundingClientRect();
    element.style.left = `${button.left}px`;
    element.style.bottom = `${window.innerHeight - button.top + 8}px`;
  }
</script>

<div bind:this={root} class="relative mt-2">
  <button
    type="button"
    onclick={() => {
      open = !open;
    }}
    aria-haspopup="dialog"
    aria-expanded={open}
    aria-label={`Account: ${mail.email}${addressTrouble === null ? "" : ". Your @hafa.cc address isn't set up"}`}
    title={mail.email}
    class="w-full h-11 flex items-center gap-3 px-1.5 group-data-[collapsed=true]/sidebar:h-10 group-data-[collapsed=true]/sidebar:px-[calc((2.5rem-32px)/2)] group-data-[collapsed=true]/sidebar:group-hover/sidebar:h-11 group-data-[collapsed=true]/sidebar:group-hover/sidebar:px-1.5 rounded-full group-data-[collapsed=true]/sidebar:rounded-full group-data-[collapsed=true]/sidebar:group-hover/sidebar:rounded-full text-left hover:bg-sidebar-hover transition-colors"
  >
    <IndicatorDot show={addressTrouble !== null} tone="warning" round>
      <Avatar {person} />
    </IndicatorDot>
    <span
      class="flex-1 min-w-0 leading-[18px] group-data-[collapsed=true]/sidebar:hidden group-data-[collapsed=true]/sidebar:group-hover/sidebar:block"
    >
      <span class="block text-[13px] font-semibold truncate">{mail.email}</span>
      {#if mail.offline}
        <span class="block text-xs text-text-secondary">Offline</span>
      {/if}
    </span>
  </button>
  {#if open}
    <!-- fixed, so the collapsed sidebar's clipping never cuts it off; placed over the button, as wide as the open sidebar's. -->
    <div
      bind:this={menu}
      out:closeMenu
      {@attach popover({
        onClose: () => {
          open = false;
        },
        onKey: (event) => {
          if (menu) moveMenuFocus(event, menu);
        },
      })}
      {@attach placeAbove}
      role="dialog"
      aria-label="Account"
      class={[menuPanel, "fixed w-[13.5rem] z-30 flex flex-col"]}
    >
      <div class={menuHeading} title={mail.email}>
        <span class="truncate">{mail.email}</span>
      </div>
      <ThemeSegmented inMenu />
      <hr class={[menuDivider, "mt-2"]}>
      <button
        type="button"
        data-menu-row
        onclick={() => {
          open = false;
          onSettings();
        }}
        class={menuItem}
      >
        <IndicatorDot
          show={addressTrouble !== null}
          tone="warning"
          ring="var(--color-surface-raised)"
        >
          <Settings class={menuIcon} aria-hidden="true" />
        </IndicatorDot>
        <span class="flex-1 min-w-0 truncate">Settings</span>
      </button>
      <NotificationsToggle />
      <hr class={menuDivider}>
      <button
        type="button"
        data-menu-row
        onclick={() => {
          open = false;
          onSignOut();
        }}
        class={menuItem}
      >
        <LogOut class={menuIcon} aria-hidden="true" />
        <span class="flex-1 min-w-0 truncate">Sign out</span>
      </button>
    </div>
  {/if}
</div>
