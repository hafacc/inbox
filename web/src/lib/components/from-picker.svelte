<!-- @component The composer's From address and the menu of addresses to send as. -->
<script lang="ts">
  import { addressKey } from "@inbox/shared/compose";
  import Check from "@lucide/svelte/icons/check";
  import ChevronDown from "@lucide/svelte/icons/chevron-down";
  import { getComposeHub } from "../compose/compose-hub.svelte";
  import { ROUTE_TEXT } from "../compose/send-as";
  import Avatar from "./avatar.svelte";
  import {
    menuHeading,
    menuItemTall,
    menuPanel,
    menuSide,
    moveMenuFocus,
  } from "./menu";
  import { closeMenu } from "./menu-motion";
  import { popover } from "./popover";

  let {
    value = $bindable(),
    onChange,
    tone = "accent",
  }: {
    value: string;
    onChange: () => void;
    tone?: "accent" | "muted";
  } = $props();

  const hub = getComposeHub();
  let open = $state(false);
  let menu = $state<HTMLDivElement>();

  function choose(email: string) {
    open = false;
    if (addressKey(email) === addressKey(value)) return;
    value = email;
    onChange();
  }
</script>

<div class="relative">
  <button
    type="button"
    aria-haspopup="menu"
    aria-expanded={open}
    aria-label={`From: ${value}`}
    disabled={hub.fromOptions.length < 2}
    onclick={() => {
      open = !open;
    }}
    class={[
      "h-7 flex items-center gap-1 pl-2 pr-1.5 rounded-full text-[13px] font-medium text-text disabled:pr-2 disabled:cursor-default",
      tone === "accent" ? "bg-accent-soft" : "bg-surface-muted",
    ]}
  >
    {value}
    {#if hub.fromOptions.length > 1}
      <ChevronDown class="w-3.5 h-3.5 text-text-secondary" aria-hidden="true" />
    {/if}
  </button>
  {#if open}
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
        fit: true,
      })}
      role="menu"
      aria-label="Send as"
      class={[
        menuPanel,
        "absolute z-40 left-0 w-[340px] max-w-[calc(100vw-2rem)] overflow-y-auto flex flex-col gap-0.5",
        menuSide(false),
      ]}
    >
      <div class={menuHeading}>Send as</div>
      {#each hub.fromOptions as option (option.mailbox.email)}
        {@const checked =
          addressKey(option.mailbox.email) === addressKey(value)}
        <button
          type="button"
          role="menuitemradio"
          aria-checked={checked}
          onclick={() => choose(option.mailbox.email)}
          class={[menuItemTall, checked && "bg-accent-soft!"]}
        >
          <Avatar person={option.mailbox} size={32} text="text-xs" />
          <span class="flex-1 min-w-0 leading-[18px]">
            <span class="flex items-center gap-1.5 min-w-0">
              <span class="truncate text-sm font-medium"
                >{option.mailbox.email}</span
              >
              {#if option.route === "hafa"}
                <span
                  class="shrink-0 h-[18px] px-1.5 rounded-full bg-accent text-on-accent text-[11px] font-semibold leading-[18px]"
                  >hafa.cc</span
                >
              {/if}
            </span>
            <span class="block truncate text-xs text-text-secondary">
              {option.mailbox.name
                ? `${option.mailbox.name} · `
                : ""}{ROUTE_TEXT[option.route]}
            </span>
          </span>
          <span
            class={[
              "w-5 h-5 shrink-0 rounded-full flex items-center justify-center transition-colors",
              checked
                ? "bg-accent text-on-accent"
                : "border border-border-strong",
            ]}
          >
            {#if checked}
              <Check class="w-3 h-3" aria-hidden="true" />
            {/if}
          </span>
        </button>
      {/each}
    </div>
  {/if}
</div>
