<!-- @component the phone's bar of actions while anything is selected, in the bar of views' place: Done (Move to inbox), Snooze (Wake now), Pin and Label where they apply, and More with the rest (`selectionBar`), Delete last in the danger color. Snooze and Label open their sheets; every other action ends the selection. -->
<script lang="ts">
  import {
    type SelectionBarAction,
    selectionBar,
  } from "@inbox/shared/selection";
  import AlarmClockOff from "@lucide/svelte/icons/alarm-clock-off";
  import Check from "@lucide/svelte/icons/check";
  import Clock from "@lucide/svelte/icons/clock";
  import Inbox from "@lucide/svelte/icons/inbox";
  import Mail from "@lucide/svelte/icons/mail";
  import MailOpen from "@lucide/svelte/icons/mail-open";
  import OctagonAlert from "@lucide/svelte/icons/octagon-alert";
  import Pin from "@lucide/svelte/icons/pin";
  import PinOff from "@lucide/svelte/icons/pin-off";
  import ShieldCheck from "@lucide/svelte/icons/shield-check";
  import Tag from "@lucide/svelte/icons/tag";
  import Trash2 from "@lucide/svelte/icons/trash-2";
  import { getMailState, SELECTION_MENU } from "../mail-state.svelte";
  import ActionBar, { type ActionSlot } from "./action-bar.svelte";
  import ActionSheet, { type SheetAction } from "./action-sheet.svelte";
  import LabelMenu from "./label-menu.svelte";
  import SnoozePopover from "./snooze-popover.svelte";

  const mail = getMailState();
  const offer = $derived(mail.selectionOffer);
  const placed = $derived(selectionBar(offer.available));
  const snoozeOpen = $derived(mail.snoozeMenuFor === SELECTION_MENU);
  const labelOpen = $derived(mail.labelMenuFor === SELECTION_MENU);
  let moreOpen = $state(false);

  function look(action: SelectionBarAction): ActionSlot & SheetAction {
    switch (action) {
      case "done":
        return { id: action, label: "Done", icon: Check, done: true };
      case "inbox":
        return { id: action, label: "Move to inbox", icon: Inbox };
      case "snooze":
        return {
          id: action,
          label: "Snooze",
          icon: Clock,
          popup: "menu",
          open: snoozeOpen,
        };
      case "wake":
        return { id: action, label: "Wake now", icon: AlarmClockOff };
      case "pin":
        return offer.pinOn
          ? { id: action, label: "Pin", icon: Pin }
          : { id: action, label: "Unpin", icon: PinOff };
      case "label":
        return {
          id: action,
          label: "Label",
          icon: Tag,
          popup: "dialog",
          open: labelOpen,
        };
      case "read":
        return offer.unreadOn
          ? { id: action, label: "Mark unread", icon: Mail }
          : { id: action, label: "Mark read", icon: MailOpen };
      case "spam":
        return offer.spamOn
          ? { id: action, label: "Report spam", icon: OctagonAlert }
          : { id: action, label: "Not spam", icon: ShieldCheck };
      case "delete":
        return offer.untrash
          ? { id: action, label: "Move to inbox", icon: Inbox }
          : { id: action, label: "Delete", icon: Trash2, danger: true };
    }
  }

  function run(id: string): void {
    const action = id as SelectionBarAction;
    if (action === "snooze") {
      if (snoozeOpen) mail.closeSnoozeMenu();
      else mail.openSnoozeMenu(SELECTION_MENU);
    } else if (action === "label") mail.toggleLabelMenu(SELECTION_MENU);
    else if (action === "read") mail.actOnSelection("unread");
    else mail.actOnSelection(action);
  }
</script>

<ActionBar
  label="Selected items"
  slots={placed.bar.map(look)}
  {moreOpen}
  onPick={run}
  onMore={placed.more.length > 0 ? () => (moreOpen = true) : undefined}
  class="z-20"
/>
<ActionSheet
  open={moreOpen}
  title={`${mail.selectedCount} selected`}
  actions={placed.more.map(look)}
  onPick={run}
  onClose={() => (moreOpen = false)}
/>
{#if snoozeOpen}
  <SnoozePopover
    onPick={(epoch, source, key) => mail.snoozeSelection(epoch, source, key)}
    onClose={mail.closeSnoozeMenu}
  />
{/if}
{#if labelOpen}
  <LabelMenu
    threadIds={mail.selectionThreadIds}
    todoIds={mail.selectionTodoIds}
  />
{/if}
