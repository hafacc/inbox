<!-- @component the phone's bar of actions, floating at the bottom of the screen in the bar of views' place and look, across the full width: a selection's actions, or an open thread's. Its slots run `onPick`, and More, last, opens the rest (`ActionSheet`). It steps aside while a text field has the keyboard up. -->
<script lang="ts" module>
  import type { IconType } from "./icons";

  /** one slot of the bar. */
  export type ActionSlot = {
    /** what it does, handed to `onPick` */
    id: string;
    /** its name, shown under its icon */
    label: string;
    /** its glyph */
    icon: IconType;
    /** its tooltip, when it has a key */
    title?: string;
    /** whether it is drawn in Done's green */
    done?: boolean;
    /** the kind of popup it opens, if any */
    popup?: "menu" | "dialog";
    /** whether that popup is open */
    open?: boolean;
  };
</script>

<script lang="ts">
  import Ellipsis from "@lucide/svelte/icons/ellipsis";
  import type { ClassValue } from "svelte/elements";
  import { screenKeyboard } from "../screen-keyboard.svelte";

  let {
    label,
    slots,
    moreOpen,
    onPick,
    onMore,
    class: className = "",
  }: {
    /** its accessible name */
    label: string;
    /** its slots, left to right, before More */
    slots: readonly ActionSlot[];
    /** whether the More sheet is open */
    moreOpen: boolean;
    /** run slot `id` */
    onPick: (id: string) => void;
    /** open the More sheet; without, there is no More slot */
    onMore?: () => void;
    /** classes added to the bar's strip (its stacking, over an open thread) */
    class?: ClassValue;
  } = $props();

  // the smallest a slot's name shrinks to, as on Android.
  const LABEL_MIN_PX = 8;

  /**
   * shrink a slot's name (`text`) until it fits its slot on one line, as Android's bar does, rather
   * than cutting it short; it grows back as the slot widens.
   */
  function fitLabel(node: HTMLElement, text: string) {
    const fit = () => {
      node.style.fontSize = "";
      if (text === "" || node.scrollWidth <= node.clientWidth) return;
      const full = Number.parseFloat(getComputedStyle(node).fontSize);
      const size = (full * node.clientWidth) / node.scrollWidth;
      node.style.fontSize = `${Math.max(LABEL_MIN_PX, Math.floor(size * 2) / 2)}px`;
    };
    fit();
    const observer = new ResizeObserver(fit);
    observer.observe(node.parentElement ?? node);
    return () => observer.disconnect();
  }

  const labelClass = "block max-w-full overflow-hidden whitespace-nowrap";

  const slotClass =
    "flex-1 min-w-0 flex flex-col items-center justify-center gap-[3px] rounded-[26px] text-[11px] leading-none font-medium transition-colors duration-150 active:bg-surface-hover";
</script>

<div
  class={[
    "fixed inset-x-0 bottom-0 pt-2.5 pb-safe-4 px-safe-4 flex items-center bg-linear-to-t from-bg from-55% to-transparent pointer-events-none transition-[translate,opacity] duration-200 ease-out",
    screenKeyboard.typing &&
      "translate-y-[calc(100%+1rem+var(--safe-bottom))] opacity-0",
    className,
  ]}
>
  <div
    role="toolbar"
    aria-label={label}
    class={[
      "flex-1 min-w-0 h-[60px] p-1 flex rounded-full bg-surface-raised shadow-pop animate-fade-in",
      !screenKeyboard.typing && "pointer-events-auto",
    ]}
  >
    {#each slots as slot (slot.id)}
      <button
        type="button"
        title={slot.title}
        aria-haspopup={slot.popup}
        aria-expanded={slot.popup === undefined ? undefined : !!slot.open}
        onclick={() => onPick(slot.id)}
        class={[
          slotClass,
          slot.open
            ? "bg-accent-soft text-accent-strong"
            : slot.done
              ? "text-done"
              : "text-text-secondary hover:text-text",
        ]}
      >
        <slot.icon class="w-[22px] h-[22px]" aria-hidden="true" />
        <span {@attach (node) => fitLabel(node, slot.label)} class={labelClass}
          >{slot.label}</span
        >
      </button>
    {/each}
    {#if onMore}
      <button
        type="button"
        aria-haspopup="dialog"
        aria-expanded={moreOpen}
        onclick={onMore}
        class={[
          slotClass,
          moreOpen
            ? "bg-accent-soft text-accent-strong"
            : "text-text-secondary hover:text-text",
        ]}
      >
        <Ellipsis class="w-[22px] h-[22px]" aria-hidden="true" />
        <span {@attach (node) => fitLabel(node, "More")} class={labelClass}
          >More</span
        >
      </button>
    {/if}
  </div>
</div>
