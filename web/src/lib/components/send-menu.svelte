<!-- @component the menu beside Send: on a reply, the other way to send (Send & done, or plain Send when Send marks the thread done); then the schedule-send times (shifted when "Vary scheduled send times" is on), the last custom time and the picker; on a reply, whether scheduling marks the thread done. -->
<script lang="ts">
  import {
    SCHEDULE_DONE_LABEL,
    type SendChoice,
  } from "@inbox/shared/send-done";
  import { PICK_DATE_TIME_LABEL } from "@inbox/shared/send-suggest";
  import type { SnoozeSource } from "@inbox/shared/snooze-suggest";
  import { formatWakeTime } from "@inbox/shared/time-format";
  import CalendarClock from "@lucide/svelte/icons/calendar-clock";
  import Check from "@lucide/svelte/icons/check";
  import History from "@lucide/svelte/icons/history";
  import Send from "@lucide/svelte/icons/send";
  import Square from "@lucide/svelte/icons/square";
  import SquareCheck from "@lucide/svelte/icons/square-check";
  import { untrack } from "svelte";
  import { pushBack } from "../back-stack.svelte";
  import { getComposeHub } from "../compose/compose-hub.svelte";
  import { freshSeed, sendMenuItems } from "../compose/send-menu";
  import { inputMode } from "../input-mode.svelte";
  import CustomPicker from "./custom-picker.svelte";
  import { TIME_ROW_ICONS } from "./icons";
  import {
    menuDivider,
    menuHeading,
    menuHighlight,
    menuHint,
    menuIcon,
    menuIconSize,
    menuItem,
    menuSide,
  } from "./menu";
  import { type StepDirection, slideStep } from "./menu-motion";
  import MenuSheet from "./menu-sheet.svelte";

  let {
    onPick,
    onClose,
    other = null,
    otherKeys = null,
    onOther = () => {},
    markDone = null,
    onMarkDone = () => {},
  }: {
    // sendAt as shown; chosenAt the unshifted suggestion (null for typed times); the stats time
    onPick: (pick: {
      sendAt: number;
      chosenAt: number | null;
      source: SnoozeSource;
      keyId: string | null;
      typed: number | null;
    }) => void;
    onClose: () => void;
    /** the other way to send now, first in the menu; null for none (a new message, a scheduled one) */
    other?: SendChoice | null;
    /** its shortcut, shown beside it while the keys are held; null when hidden */
    otherKeys?: string | null;
    /** send the other way */
    onOther?: () => void;
    /** whether a time picked marks the thread done; null hides the choice (a new message) */
    markDone?: boolean | null;
    /** tick or untick marking the thread done */
    onMarkDone?: (on: boolean) => void;
  } = $props();

  const hub = getComposeHub();
  const now = Date.now();
  // One draw per opening, so the shown times hold still while the menu is open.
  const items = untrack(() =>
    sendMenuItems(
      hub.sendRows,
      now,
      {
        enabled: hub.settings.send.varySendTimes,
        maxMinutes: hub.settings.send.varySendMaxMinutes,
      },
      freshSeed(),
    ),
  );
  const last = untrack(() => hub.sendLastRow);
  let step = $state<"menu" | "custom">("menu");
  // rows in order: the other way to send, the times, the last custom time, the picker, Mark done.
  const first = untrack(() => (other === null ? 0 : 1));
  // opened from the keyboard the first time is lit, so Enter schedules; never the other way to send,
  // so opening the menu and pressing Enter can't send. Opened by a press, nothing is lit.
  let highlight = $state(untrack(() => (inputMode.keyboard ? first : -1)));
  const customIndex = first + items.length + (last ? 1 : 0);
  const toggleIndex = untrack(() => (markDone === null ? -1 : customIndex + 1));
  const choices = customIndex + 1 + (toggleIndex === -1 ? 0 : 1);
  // Back from a deeper step returns to the choices, not out of the menu.
  $effect(() => {
    if (step === "menu") return;
    return untrack(() =>
      pushBack(() => {
        step = "menu";
      }),
    );
  });

  const stepDirection = (): StepDirection =>
    step === "menu" ? "back" : "forward";

  function pickIndex(index: number) {
    if (index === 0 && first === 1) {
      onOther();
      return;
    }
    if (index === toggleIndex) {
      onMarkDone(!markDone);
      return;
    }
    const item = items[index - first];
    if (item) {
      onPick({
        sendAt: item.sendAt,
        chosenAt: item.chosenAt,
        source: "suggestion",
        keyId: item.keyId,
        typed: null,
      });
    } else if (last && index === first + items.length) {
      onPick({
        sendAt: last.time,
        chosenAt: null,
        source: "last",
        keyId: null,
        typed: last.time,
      });
    } else {
      step = "custom";
    }
  }

  function onKey(event: KeyboardEvent) {
    if (event.key === "Escape") {
      if (step === "custom") {
        event.preventDefault();
        event.stopPropagation();
        step = "menu";
      }
      return;
    }
    if (step !== "menu") return;
    if (event.metaKey || event.ctrlKey || event.altKey) return;
    const digit = Number.parseInt(event.key, 10);
    let handled = true;
    if (digit >= 1 && digit <= items.length) pickIndex(first + digit - 1);
    else if (event.key === "d") step = "custom";
    else if (event.key === "ArrowDown" || event.key === "j") {
      highlight = (highlight + 1) % choices;
    } else if (event.key === "ArrowUp" || event.key === "k") {
      highlight =
        highlight < 0 ? choices - 1 : (highlight - 1 + choices) % choices;
    } else if (event.key === "Enter") {
      if (highlight >= 0) pickIndex(highlight);
    } else handled = false;
    if (handled || event.key.length === 1) {
      event.preventDefault();
      event.stopPropagation();
    }
  }
</script>

<MenuSheet
  label="Send options"
  role="menu"
  {onClose}
  {onKey}
  prefer="above"
  anchored={(above) => [
    "absolute z-40 left-0 rounded-raised bg-surface-raised shadow-pop animate-rise",
    step === "menu" && "w-[296px]",
    menuSide(above),
  ]}
>
  <div class="grid overflow-hidden">
    {#key step}
      <div
        class="[grid-area:1/1] min-w-0"
        in:slideStep={{ direction: stepDirection, leaving: false }}
        out:slideStep={{ direction: stepDirection, leaving: true }}
      >
        {#if step === "custom"}
          <CustomPicker
            quickTimes={hub.sendQuickTimes}
            action="Schedule"
            result="Sends"
            onPick={(epoch) =>
              onPick({
                sendAt: epoch,
                chosenAt: null,
                source: "custom",
                keyId: null,
                typed: epoch,
              })}
            onBack={() => {
              step = "menu";
            }}
          />
        {:else}
          <div class="p-2">
            {#if other !== null}
              <button
                type="button"
                role="menuitem"
                onclick={() => pickIndex(0)}
                onmouseenter={() => {
                  highlight = 0;
                }}
                class={[menuItem, highlight === 0 && menuHighlight]}
              >
                {#if other.done}
                  <Check class={menuIcon} aria-hidden="true" />
                {:else}
                  <Send class={menuIcon} aria-hidden="true" />
                {/if}
                <span class="flex-1 min-w-0 truncate">{other.label}</span>
                {#if otherKeys !== null}
                  <kbd class={[menuHint, "font-sans"]}>{otherKeys}</kbd>
                {/if}
              </button>
              <hr class={menuDivider}>
            {/if}
            <div class={menuHeading}>Send at</div>
            {#each items as item, index (item.keyId)}
              {@const Icon = TIME_ROW_ICONS[item.icon]}
              <button
                type="button"
                role="menuitem"
                title={`Press ${index + 1}`}
                onclick={() => pickIndex(first + index)}
                onmouseenter={() => {
                  highlight = first + index;
                }}
                class={[menuItem, highlight === first + index && menuHighlight]}
              >
                <Icon class={menuIcon} aria-hidden="true" />
                <span class="flex-1 min-w-0 truncate">{item.text}</span>
                <span class={menuHint}>
                  {formatWakeTime(item.sendAt, now)}
                </span>
              </button>
            {/each}
            {#if last}
              <button
                type="button"
                role="menuitem"
                onclick={() => pickIndex(first + items.length)}
                onmouseenter={() => {
                  highlight = first + items.length;
                }}
                class={[
                  menuItem,
                  highlight === first + items.length && menuHighlight,
                ]}
              >
                <History class={menuIcon} aria-hidden="true" />
                <span class="flex-1 min-w-0 truncate">{last.text}</span>
                <span class={menuHint}>
                  {formatWakeTime(last.time, now)}
                </span>
              </button>
            {/if}
            <hr class={menuDivider}>
            <button
              type="button"
              role="menuitem"
              title="Press d"
              onclick={() => {
                step = "custom";
              }}
              onmouseenter={() => {
                highlight = customIndex;
              }}
              class={[menuItem, highlight === customIndex && menuHighlight]}
            >
              <CalendarClock class={menuIcon} aria-hidden="true" />
              <span class="flex-1 min-w-0">{PICK_DATE_TIME_LABEL}</span>
            </button>
            {#if markDone !== null}
              <hr class={menuDivider}>
              <button
                type="button"
                role="menuitemcheckbox"
                aria-checked={markDone}
                onclick={() => pickIndex(toggleIndex)}
                onmouseenter={() => {
                  highlight = toggleIndex;
                }}
                class={[menuItem, highlight === toggleIndex && menuHighlight]}
              >
                {#if markDone}
                  <SquareCheck
                    class={[menuIconSize, "text-accent"]}
                    aria-hidden="true"
                  />
                {:else}
                  <Square class={menuIcon} aria-hidden="true" />
                {/if}
                <span class="flex-1 min-w-0 truncate"
                  >{SCHEDULE_DONE_LABEL}</span
                >
              </button>
            {/if}
          </div>
        {/if}
      </div>
    {/key}
  </div>
</MenuSheet>
