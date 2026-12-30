// how a thread's actions look wherever they are drawn: their icons and names.
import type { ThreadAction } from "@inbox/shared/view-filter";
import AlarmClockOff from "@lucide/svelte/icons/alarm-clock-off";
import Check from "@lucide/svelte/icons/check";
import Clock from "@lucide/svelte/icons/clock";
import Funnel from "@lucide/svelte/icons/funnel";
import Inbox from "@lucide/svelte/icons/inbox";
import ListPlus from "@lucide/svelte/icons/list-plus";
import Mail from "@lucide/svelte/icons/mail";
import MailOpen from "@lucide/svelte/icons/mail-open";
import OctagonAlert from "@lucide/svelte/icons/octagon-alert";
import Pencil from "@lucide/svelte/icons/pencil";
import Pin from "@lucide/svelte/icons/pin";
import PinOff from "@lucide/svelte/icons/pin-off";
import ShieldCheck from "@lucide/svelte/icons/shield-check";
import Tag from "@lucide/svelte/icons/tag";
import Trash2 from "@lucide/svelte/icons/trash-2";
import type { IconType } from "./components/icons";

/** Each thread action's icon; the importance marker draws its own. */
export const ACTION_ICONS: Record<ThreadAction, IconType | null> = {
  done: Check,
  inbox: Inbox,
  snooze: Clock,
  wake: AlarmClockOff,
  pin: Pin,
  unpin: PinOff,
  addTodo: ListPlus,
  editTodo: Pencil,
  label: Tag,
  important: null,
  unimportant: null,
  read: MailOpen,
  unread: Mail,
  spam: OctagonAlert,
  notSpam: ShieldCheck,
  delete: Trash2,
  untrash: Inbox,
  filter: Funnel,
};

/** A thread action's name; Snooze on a `snoozed` thread changes its time. */
export function threadActionWords(
  action: ThreadAction,
  snoozed: boolean,
): string {
  switch (action) {
    case "done":
      return "Done";
    case "inbox":
      return "Move to inbox";
    case "snooze":
      return snoozed ? "Change snooze time" : "Snooze";
    case "wake":
      return "Wake now";
    case "pin":
      return "Pin";
    case "unpin":
      return "Unpin";
    case "addTodo":
      return "Add todo";
    case "editTodo":
      return "Edit todo";
    case "label":
      return "Label";
    case "important":
      return "Mark important";
    case "unimportant":
      return "Mark not important";
    case "read":
      return "Mark read";
    case "unread":
      return "Mark unread";
    case "spam":
      return "Report spam";
    case "notSpam":
      return "Not spam";
    case "delete":
      return "Delete";
    case "untrash":
      return "Move to inbox";
    case "filter":
      return "Filter mail like this";
  }
}
