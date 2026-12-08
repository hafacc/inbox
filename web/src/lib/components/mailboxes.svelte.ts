import { outboxShownAt } from "@inbox/shared/send-suggest";
import CircleCheck from "@lucide/svelte/icons/circle-check";
import Clock from "@lucide/svelte/icons/clock";
import ClockArrowUp from "@lucide/svelte/icons/clock-arrow-up";
import FileIcon from "@lucide/svelte/icons/file";
import Inbox from "@lucide/svelte/icons/inbox";
import ListTodo from "@lucide/svelte/icons/list-todo";
import OctagonAlert from "@lucide/svelte/icons/octagon-alert";
import Send from "@lucide/svelte/icons/send";
import type { ComposeHub } from "../compose/compose-hub.svelte";
import type { MailState } from "../mail-state.svelte";
import type { VIEW_TITLES } from "../views";
import type { IconType } from "./icons";

/** A mailbox the app lists: one of the views with a fixed name. */
export type MailboxKind = keyof typeof VIEW_TITLES;

/** A mailbox's view and its glyph. */
export type Mailbox = { kind: MailboxKind; icon: IconType };

/** Every mailbox, in the sidebar's order. */
export const MAILBOXES: readonly Mailbox[] = [
  { kind: "inbox", icon: Inbox },
  { kind: "snoozed", icon: Clock },
  { kind: "outbox", icon: ClockArrowUp },
  { kind: "done", icon: CircleCheck },
  { kind: "todos", icon: ListTodo },
  { kind: "sent", icon: Send },
  { kind: "drafts", icon: FileIcon },
  { kind: "spam", icon: OctagonAlert },
];

/** The listed mailboxes and their counts, live. */
export type MailboxList = {
  /** the mailboxes shown now: the Outbox while it has a send to list, Todos while todos are on */
  readonly shown: Mailbox[];
  /** each mailbox's count, where it has one */
  readonly counts: Partial<Record<MailboxKind, number>>;
};

/**
 * The mailboxes to list and their counts. The Outbox is listed while it is shown or holds a send
 * due to be listed (`outboxShownAt`), so a timer brings it in on time; call it while a component
 * initializes.
 */
export function mailboxList(mail: MailState, hub: ComposeHub): MailboxList {
  const counts = $derived<Partial<Record<MailboxKind, number>>>({
    inbox: mail.inboxRows.length,
    snoozed: mail.snoozedCount,
    outbox: hub.pending.length + hub.held.length,
    drafts: mail.draftCount,
    todos: mail.activeTodos.length,
  });

  // Bumped when a held-up send reaches the moment the Outbox should be listed.
  let outboxTick = $state(0);
  const outboxTiming = $derived.by(() => {
    void outboxTick;
    const now = Date.now();
    // A send held on the device counts as waiting for when it was meant to go.
    const held = hub.held.map(({ sendAt }) => ({ status: "waiting", sendAt }));
    return { now, shownAt: outboxShownAt([...hub.pending, ...held], now) };
  });
  const showOutbox = $derived(
    mail.view.kind === "outbox" || outboxTiming.shownAt === outboxTiming.now,
  );

  $effect(() => {
    const { now, shownAt } = outboxTiming;
    if (shownAt === null || shownAt <= now) return;
    const timer = setTimeout(() => outboxTick++, shownAt - now);
    return () => clearTimeout(timer);
  });

  const shown = $derived(
    MAILBOXES.filter(
      (mailbox) =>
        (mailbox.kind !== "outbox" || showOutbox) &&
        (mailbox.kind !== "todos" || mail.todos.enabled),
    ),
  );

  return {
    get shown() {
      return shown;
    },
    get counts() {
      return counts;
    },
  };
}
