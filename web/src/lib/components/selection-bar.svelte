<!-- @component the bar while threads, todos or whole bundles are selected: how many, a way to clear them, Select all, and, wider than a phone, the actions that apply to all of them at once (`selectionOffer`); at phone width it is the top bar, and the actions are on the bar at the bottom (`SelectionActions`). Threads and todos together get only Done, Snooze, Pin, Label and Delete; Mark read, Spam and Move to inbox need threads. Delete moves threads to the trash and deletes todos, or, with only threads all in the trash, moves them to the inbox. Done takes the threads in the inbox or snoozed and Move to inbox the rest, both showing when the selection holds both. -->
<script lang="ts">
  import AlarmClockOff from "@lucide/svelte/icons/alarm-clock-off";
  import Check from "@lucide/svelte/icons/check";
  import Clock from "@lucide/svelte/icons/clock";
  import Inbox from "@lucide/svelte/icons/inbox";
  import ListChecks from "@lucide/svelte/icons/list-checks";
  import ListX from "@lucide/svelte/icons/list-x";
  import Mail from "@lucide/svelte/icons/mail";
  import MailOpen from "@lucide/svelte/icons/mail-open";
  import OctagonAlert from "@lucide/svelte/icons/octagon-alert";
  import Pin from "@lucide/svelte/icons/pin";
  import PinOff from "@lucide/svelte/icons/pin-off";
  import ShieldCheck from "@lucide/svelte/icons/shield-check";
  import Tag from "@lucide/svelte/icons/tag";
  import Trash2 from "@lucide/svelte/icons/trash-2";
  import X from "@lucide/svelte/icons/x";
  import { getComposeHub } from "../compose/compose-hub.svelte";
  import { getMailState, SELECTION_MENU } from "../mail-state.svelte";
  import { keyLabel, keyTitle, shiftKey } from "../shortcuts";
  import { iconButton, openColors } from "./icon-button";
  import LabelMenu from "./label-menu.svelte";
  import SnoozePopover from "./snooze-popover.svelte";

  let {
    phone = false,
  }: {
    /** the phone's top bar, whose actions are on the bar of actions at the bottom (`SelectionActions`) */
    phone?: boolean;
  } = $props();

  const mail = getMailState();
  const hub = getComposeHub();
  const offer = $derived(mail.selectionOffer);
  const offers = (action: (typeof offer.available)[number]) =>
    offer.available.includes(action);
  const deleteWords = $derived(offer.untrash ? "Move to inbox" : "Delete");
  const allWords = $derived(mail.allSelected ? "Select none" : "Select all");
  const snoozeOpen = $derived(mail.snoozeMenuFor === SELECTION_MENU);
  const labelOpen = $derived(mail.labelMenuFor === SELECTION_MENU);
  const shortcuts = $derived(hub.settings.shortcuts);
  const quietButton = iconButton("medium");
  const openButton = iconButton("medium", openColors);
  const pinWords = $derived(offer.pinOn ? "Pin" : "Unpin");
  const readWords = $derived(offer.unreadOn ? "Mark unread" : "Mark read");
  const readKey = $derived(shiftKey(offer.unreadOn ? "U" : "I"));
  const spamWords = $derived(offer.spamOn ? "Report spam" : "Not spam");
</script>

<div
  role="toolbar"
  aria-label="Selected items"
  class="w-full flex items-center gap-0.5 sm:gap-1 animate-fade-in"
>
  <button
    type="button"
    aria-label="Clear selection (Esc)"
    title="Clear selection  Esc"
    onclick={() => mail.dispatch({ type: "clearSelection" })}
    class={quietButton}
  >
    <X class="w-5 h-5" />
  </button>
  <span
    class="pl-1 text-[15px] font-semibold tabular-nums whitespace-nowrap"
    aria-live="polite"
  >
    {mail.selectedCount}
    <span class={phone ? undefined : "max-sm:sr-only"}>selected</span>
  </span>
  {#if !phone}
    <button
      type="button"
      aria-label={allWords}
      title={allWords}
      onclick={mail.selectAll}
      class="relative ml-1 h-9 shrink-0 flex items-center gap-1.5 px-2.5 rounded-full text-[13px] font-medium text-text-secondary hover:bg-surface-hover hover:text-text transition-colors pointer-coarse:after:absolute pointer-coarse:after:-inset-y-1.5 pointer-coarse:after:inset-x-0 pointer-coarse:after:content-['']"
    >
      {#if mail.allSelected}
        <ListX class="w-[18px] h-[18px]" aria-hidden="true" />
      {:else}
        <ListChecks class="w-[18px] h-[18px]" aria-hidden="true" />
      {/if}
      <span class="hidden sm:inline">{allWords}</span>
    </button>
  {/if}
  <span class="flex-1"></span>
  {#if phone}
    <button
      type="button"
      aria-label={allWords}
      title={allWords}
      onclick={mail.selectAll}
      class={quietButton}
    >
      {#if mail.allSelected}
        <ListX class="w-5 h-5" aria-hidden="true" />
      {:else}
        <ListChecks class="w-5 h-5" aria-hidden="true" />
      {/if}
    </button>
  {:else}
    {#if offers("wake")}
      <button
        type="button"
        onclick={() => mail.actOnSelection("wake")}
        class="relative h-9 shrink-0 flex items-center gap-1.5 px-3 rounded-full border border-border text-[13px] font-medium hover:bg-surface-hover transition-colors pointer-coarse:after:absolute pointer-coarse:after:-inset-y-1.5 pointer-coarse:after:inset-x-0 pointer-coarse:after:content-['']"
      >
        <AlarmClockOff class="w-4 h-4" aria-hidden="true" />
        <span class="max-sm:sr-only">Wake now</span>
      </button>
    {/if}
    {#if offers("snooze")}
      <div class="relative">
        <button
          type="button"
          aria-label={keyLabel("Snooze", "b", shortcuts)}
          title={keyTitle("Snooze", "b", shortcuts)}
          aria-haspopup="menu"
          aria-expanded={snoozeOpen}
          onclick={() => {
            if (snoozeOpen) mail.closeSnoozeMenu();
            else mail.openSnoozeMenu(SELECTION_MENU);
          }}
          class={snoozeOpen ? openButton : quietButton}
        >
          <Clock class="w-[18px] h-[18px]" />
        </button>
        {#if snoozeOpen}
          <SnoozePopover
            onPick={(epoch, source, key) =>
              mail.snoozeSelection(epoch, source, key)}
            onClose={mail.closeSnoozeMenu}
          />
        {/if}
      </div>
    {/if}
    {#if offers("pin")}
      <button
        type="button"
        aria-label={keyLabel(pinWords, "p", shortcuts)}
        title={keyTitle(pinWords, "p", shortcuts)}
        onclick={() => mail.actOnSelection("pin")}
        class={quietButton}
      >
        {#if offer.pinOn}
          <Pin class="w-[18px] h-[18px]" />
        {:else}
          <PinOff class="w-[18px] h-[18px]" />
        {/if}
      </button>
    {/if}
    {#if offers("label")}
      <div class="relative">
        <button
          type="button"
          aria-label={keyLabel("Label", "l", shortcuts)}
          title={keyTitle("Label", "l", shortcuts)}
          aria-haspopup="dialog"
          aria-expanded={labelOpen}
          onclick={() => mail.toggleLabelMenu(SELECTION_MENU)}
          class={labelOpen ? openButton : quietButton}
        >
          <Tag class="w-[18px] h-[18px]" />
        </button>
        {#if labelOpen}
          <LabelMenu
            threadIds={mail.selectionThreadIds}
            todoIds={mail.selectionTodoIds}
          />
        {/if}
      </div>
    {/if}
    {#if offers("read")}
      <button
        type="button"
        aria-label={keyLabel(readWords, readKey, shortcuts)}
        title={keyTitle(readWords, readKey, shortcuts)}
        onclick={() => mail.actOnSelection("unread")}
        class={quietButton}
      >
        {#if offer.unreadOn}
          <Mail class="w-[18px] h-[18px]" />
        {:else}
          <MailOpen class="w-[18px] h-[18px]" />
        {/if}
      </button>
    {/if}
    {#if offers("spam")}
      <button
        type="button"
        aria-label={keyLabel(spamWords, "!", shortcuts)}
        title={keyTitle(spamWords, "!", shortcuts)}
        onclick={() => mail.actOnSelection("spam")}
        class={quietButton}
      >
        {#if offer.spamOn}
          <OctagonAlert class="w-[18px] h-[18px]" />
        {:else}
          <ShieldCheck class="w-[18px] h-[18px]" />
        {/if}
      </button>
    {/if}
    {#if offers("delete")}
      <button
        type="button"
        aria-label={keyLabel(deleteWords, "#", shortcuts)}
        title={keyTitle(deleteWords, "#", shortcuts)}
        onclick={() => mail.actOnSelection("delete")}
        class={quietButton}
      >
        {#if offer.untrash}
          <Inbox class="w-[18px] h-[18px]" />
        {:else}
          <Trash2 class="w-[18px] h-[18px]" />
        {/if}
      </button>
    {/if}
    {#if offers("inbox")}
      <button
        type="button"
        onclick={() => mail.actOnSelection("inbox")}
        title={offers("done")
          ? "Move to inbox"
          : keyTitle("Move to inbox", "e", shortcuts)}
        class="relative ml-1 h-9 shrink-0 flex items-center gap-2 pl-3.5 pr-3 rounded-full border border-border text-[13px] font-semibold hover:bg-surface-hover transition-colors pointer-coarse:after:absolute pointer-coarse:after:-inset-y-1.5 pointer-coarse:after:inset-x-0 pointer-coarse:after:content-['']"
      >
        <Inbox class="w-4 h-4" aria-hidden="true" />
        <span class="max-sm:sr-only">Move to inbox</span>
      </button>
    {/if}
    {#if offers("done")}
      <button
        type="button"
        onclick={() => mail.actOnSelection("done")}
        title={keyTitle("Done", "e", shortcuts)}
        class="relative ml-1 h-9 shrink-0 flex items-center gap-2 pl-3.5 pr-3 rounded-full bg-done-soft text-done text-[13px] font-semibold hover:brightness-95 transition pointer-coarse:after:absolute pointer-coarse:after:-inset-y-1.5 pointer-coarse:after:inset-x-0 pointer-coarse:after:content-['']"
      >
        <Check class="w-4 h-4" aria-hidden="true" />
        <span class="max-sm:sr-only">Done</span>
      </button>
    {/if}
  {/if}
</div>
