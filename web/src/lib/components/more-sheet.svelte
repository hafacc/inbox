<!-- @component the phone's More sheet, rising from the bottom over a scrim: the views the bar of views has no tab for (Sent, Drafts, the Outbox while it is listed, Spam), the labels the sidebar lists, the Focus switch, Settings, Notifications and the account with Sign out. Picking a view, a scrim tap, dragging it down, Escape or Back closes it; Settings grows it to fill the screen and fades it into the Settings page; focus stays inside while it is open. -->
<script lang="ts">
  import LogOut from "@lucide/svelte/icons/log-out";
  import Settings from "@lucide/svelte/icons/settings";
  import { cubicIn, cubicOut } from "svelte/easing";
  import { prefersReducedMotion } from "svelte/motion";
  import type { TransitionConfig } from "svelte/transition";
  import { getComposeHub } from "../compose/compose-hub.svelte";
  import { focusMode } from "../focus.svelte";
  import { getMailState } from "../mail-state.svelte";
  import { sameView, VIEW_TITLES, type View } from "../views";
  import AndroidBetaNote from "./android-beta-note.svelte";
  import Avatar from "./avatar.svelte";
  import IndicatorDot from "./indicator-dot.svelte";
  import LabelMark from "./label-mark.svelte";
  import { mailboxList } from "./mailboxes.svelte";
  import {
    menuDivider,
    menuHeading,
    menuIcon,
    menuIconSize,
    menuItem,
  } from "./menu";
  import NotificationsToggle from "./notifications-toggle.svelte";
  import { sheetDrag } from "./sheet-drag";
  import { growSheet } from "./sheet-grow";
  import Switch from "./switch.svelte";

  let {
    open,
    problem,
    onClose,
    onSignOut,
    onSettings,
  }: {
    /** whether it is shown */
    open: boolean;
    /** whether the @hafa.cc address isn't set up, marked on Settings */
    problem: boolean;
    /** close it */
    onClose: () => void;
    /** ask to sign out */
    onSignOut: () => void;
    /** show the settings */
    onSettings: () => void;
  } = $props();

  const mail = getMailState();
  const hub = getComposeHub();
  const mailboxes = mailboxList(mail, hub);
  // The mailboxes the bar has no tab for, in this order.
  const MORE_KINDS = ["sent", "drafts", "outbox", "spam"] as const;
  const moreViews = $derived(
    MORE_KINDS.flatMap((kind) => {
      const mailbox = mailboxes.shown.find((shown) => shown.kind === kind);
      return mailbox === undefined ? [] : [mailbox];
    }),
  );
  let opener: Element | null = null;
  let sheet: HTMLDialogElement | null = null;
  let content: HTMLElement | null = null;
  // settings picked: the sheet growing into its page, then grown, when it fades into the page.
  let settingsGrowth: "none" | "growing" | "grown" = "none";

  async function openSettings(): Promise<void> {
    if (settingsGrowth !== "none") return;
    if (!prefersReducedMotion.current && sheet !== null && content !== null) {
      settingsGrowth = "growing";
      // nothing in it can be picked once it starts to grow.
      content.inert = true;
      const page = import("./settings/settings-page.svelte").catch(() => {});
      await growSheet(sheet, content, sheet.getBoundingClientRect().height);
      await page;
      // closed while it grew (Escape, Back, the scrim, a drag): Settings doesn't open.
      if (settingsGrowth !== "growing") return;
      settingsGrowth = "grown";
    }
    onClose();
    onSettings();
  }

  // call off a growth into Settings still under way, putting the sheet back as it was.
  function cancelGrowth(): void {
    if (settingsGrowth !== "growing") return;
    settingsGrowth = "none";
    if (content !== null) content.inert = false;
    for (const animation of sheet?.getAnimations({ subtree: true }) ?? []) {
      animation.cancel();
    }
  }

  function close(): void {
    cancelGrowth();
    onClose();
  }

  function slideIn(_node: Element): TransitionConfig {
    if (prefersReducedMotion.current) return { duration: 0 };
    return {
      duration: 220,
      easing: cubicOut,
      css: (progress) => `transform:translateY(${(1 - progress) * 100}%)`,
    };
  }

  function slideOut(node: Element): TransitionConfig {
    node.classList.add("closing");
    // closed from outside (Back) while it grew: it slides away as usual instead.
    cancelGrowth();
    if (prefersReducedMotion.current) {
      return { duration: 0 };
    } else if (settingsGrowth === "grown") {
      settingsGrowth = "none";
      return { duration: 150, css: (progress) => `opacity:${progress}` };
    } else {
      return {
        duration: 180,
        easing: cubicIn,
        css: (progress) => `transform:translateY(${(1 - progress) * 100}%)`,
      };
    }
  }

  function show(view: View): void {
    onClose();
    mail.pickView(view);
  }
</script>

{#if open}
  <!-- biome-ignore lint/a11y/useKeyWithClickEvents: a click on the scrim closes it; Esc already does natively -->
  <dialog
    {@attach (node) => {
      opener = document.activeElement;
      sheet = node;
      node.showModal();
    }}
    {@attach sheetDrag(close)}
    in:slideIn
    out:slideOut
    onoutroend={() => {
      if (opener instanceof HTMLElement) opener.focus();
    }}
    aria-label="More"
    oncancel={(event) => {
      event.preventDefault();
      close();
    }}
    onclick={(event) => {
      if (event.target === event.currentTarget) close();
    }}
    class="sheet-dialog fixed inset-x-0 bottom-0 top-auto m-0 w-full max-w-none max-h-[85dvh] p-0 rounded-t-[28px] bg-surface-raised text-text shadow-sheet overflow-hidden"
  >
    <div
      {@attach (node) => {
        content = node;
      }}
      class="max-h-[85dvh] flex flex-col pb-safe-2"
    >
      <div
        data-sheet-handle
        class="h-6 shrink-0 flex items-center justify-center touch-none cursor-grab"
        aria-hidden="true"
      >
        <span class="w-8 h-1 rounded-full bg-border-strong"></span>
      </div>
      <div class="min-h-0 shrink overflow-y-auto overscroll-contain px-2">
        <h2 class={menuHeading}>More views</h2>
        <div class="grid grid-cols-4 gap-1 px-1">
          {#each moreViews as mailbox (mailbox.kind)}
            {@const view = { kind: mailbox.kind }}
            {@const current = sameView(mail.view, view)}
            {@const count = mailboxes.counts[mailbox.kind]}
            {@const failed = mailbox.kind === "outbox" ? hub.failedCount : 0}
            <button
              type="button"
              aria-current={current ? "page" : undefined}
              onclick={() => show(view)}
              class={[
                "h-[72px] min-w-0 flex flex-col items-center justify-center gap-1.5 rounded-2xl text-[12.5px] transition-colors",
                current
                  ? "bg-accent-soft text-accent-strong font-semibold"
                  : "text-text-secondary font-medium active:bg-surface-hover",
              ]}
            >
              <span class="relative inline-flex">
                <mailbox.icon class="w-[22px] h-[22px]" aria-hidden="true" />
                {#if failed > 0}
                  <span
                    class="absolute -top-1.5 left-[14px] min-w-[18px] h-[18px] px-1 inline-flex items-center justify-center rounded-full bg-danger text-on-danger text-[11px] font-semibold tabular-nums"
                    style:box-shadow="0 0 0 2px var(--color-surface)"
                    aria-hidden="true"
                    >{failed}</span
                  >
                  <span class="sr-only">{failed} couldn't send</span>
                {/if}
              </span>
              <span class="max-w-full truncate px-1">
                {VIEW_TITLES[mailbox.kind]}
                {#if count && failed === 0}
                  <span class="tabular-nums font-normal">{count}</span>
                {/if}
              </span>
            </button>
          {/each}
        </div>

        {#if mail.sidebarLabels.length > 0}
          <h2 class={[menuHeading, "mt-2"]}>Labels</h2>
          <div class="flex flex-col">
            {#each mail.sidebarLabels as label (label.id)}
              {@const view = { kind: "label" as const, labelId: label.id }}
              {@const current = sameView(mail.view, view)}
              {@const count = mail.labelCounts.get(label.id)}
              <button
                type="button"
                aria-current={current ? "page" : undefined}
                onclick={() => show(view)}
                class={[
                  menuItem,
                  current &&
                    "bg-accent-soft! text-accent-strong! font-semibold",
                ]}
              >
                <LabelMark {label} size={18} plain />
                <span class="flex-1 truncate">{label.name}</span>
                {#if count}
                  <span
                    class={[
                      "text-[13px] tabular-nums",
                      !current && "text-text-secondary",
                    ]}
                  >
                    {count}
                  </span>
                {/if}
              </button>
            {/each}
          </div>
        {/if}

        <hr class={menuDivider}>
        <div class="px-2">
          <Switch
            label="Focus"
            hint="Only pinned mail and todos in the inbox"
            checked={focusMode.on}
            onchange={(on) => focusMode.set(on)}
          />
        </div>
        <div class="flex flex-col">
          <button
            type="button"
            onclick={openSettings}
            aria-label={problem
              ? "Settings. Your @hafa.cc address isn't set up"
              : "Settings"}
            class={menuItem}
          >
            <IndicatorDot
              show={problem}
              tone="warning"
              ring="var(--color-surface-raised)"
            >
              <Settings class={menuIcon} aria-hidden="true" />
            </IndicatorDot>
            Settings
          </button>
          <NotificationsToggle />
        </div>
        <hr class={menuDivider}>
        <div class="flex items-center gap-3 pl-3 py-1">
          <Avatar person={{ name: "", email: mail.email }} />
          <span class="flex-1 min-w-0 leading-[18px]">
            <span class="block text-[13px] font-semibold truncate"
              >{mail.email}</span
            >
            {#if mail.offline}
              <span class="block text-xs text-text-secondary">Offline</span>
            {/if}
          </span>
          <button
            type="button"
            onclick={() => {
              onClose();
              onSignOut();
            }}
            class="h-12 shrink-0 flex items-center gap-2 px-3 rounded-full text-sm font-medium text-text-secondary outline-none hover:bg-menu-hover hover:text-text focus-visible:bg-menu-hover focus-visible:text-text transition-colors"
          >
            <LogOut class={menuIconSize} aria-hidden="true" />
            Sign out
          </button>
        </div>
        <div class="px-2"><AndroidBetaNote class="mt-2" /></div>
      </div>
    </div>
  </dialog>
{/if}
