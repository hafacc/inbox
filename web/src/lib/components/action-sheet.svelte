<!-- @component the phone's More sheet of a bar of actions (`ActionBar`), rising from the bottom over a scrim as the bar of views' More does: a title, then the actions the bar has no slot for, a destructive one in the danger color. Picking one closes it and runs it; a scrim tap, dragging it down, Escape or Back closes it. -->
<script lang="ts" module>
  import type { IconType } from "./icons";

  /** one action of the sheet. */
  export type SheetAction = {
    /** what it does, handed to `onPick` */
    id: string;
    /** its name */
    label: string;
    /** its glyph */
    icon: IconType;
    /** its tooltip, when it has a key */
    title?: string;
    /** whether it is drawn in the danger color */
    danger?: boolean;
  };
</script>

<script lang="ts">
  import { untrack } from "svelte";
  import { cubicIn, cubicOut } from "svelte/easing";
  import { prefersReducedMotion } from "svelte/motion";
  import type { TransitionConfig } from "svelte/transition";
  import { pushBack } from "../back-stack.svelte";
  import { sheetDrag } from "./sheet-drag";

  let {
    open,
    title,
    actions,
    onPick,
    onClose,
  }: {
    /** whether it is shown */
    open: boolean;
    /** what its actions act on: "3 selected", the thread's subject */
    title: string;
    /** its actions, top to bottom */
    actions: readonly SheetAction[];
    /** run action `id`, after it closed */
    onPick: (id: string) => void;
    /** close it */
    onClose: () => void;
  } = $props();

  let opener: Element | null = null;
  let dialog: HTMLDialogElement | null = $state(null);

  function slideIn(_node: Element): TransitionConfig {
    if (prefersReducedMotion.current) {
      return { duration: 0 };
    } else {
      return {
        duration: 220,
        easing: cubicOut,
        css: (progress) => `transform:translateY(${(1 - progress) * 100}%)`,
      };
    }
  }

  function slideOut(node: Element): TransitionConfig {
    node.classList.add("closing");
    if (prefersReducedMotion.current) {
      return { duration: 0 };
    } else {
      return {
        duration: 180,
        easing: cubicIn,
        css: (progress) => `transform:translateY(${(1 - progress) * 100}%)`,
      };
    }
  }

  function pick(id: string): void {
    // no longer modal while it slides away, so the action can move focus out of it.
    if (dialog?.open) {
      dialog.close();
      dialog.show();
    }
    onClose();
    onPick(id);
  }
</script>

{#if open}
  <!-- biome-ignore lint/a11y/useKeyWithClickEvents: a click on the scrim closes it; Esc already does natively -->
  <dialog
    {@attach (node) => {
      opener = document.activeElement;
      node.showModal();
      return untrack(() => pushBack(onClose));
    }}
    {@attach sheetDrag(onClose)}
    in:slideIn
    out:slideOut
    bind:this={dialog}
    onoutroend={(event) => {
      const focused = document.activeElement;
      // an action that moved focus elsewhere keeps it there.
      const left =
        focused !== null &&
        focused !== document.body &&
        !event.currentTarget.contains(focused);
      if (!left && opener instanceof HTMLElement && opener.isConnected) {
        opener.focus();
      }
    }}
    aria-label={title}
    oncancel={(event) => {
      event.preventDefault();
      onClose();
    }}
    onclick={(event) => {
      if (event.target === event.currentTarget) onClose();
    }}
    class="sheet-dialog fixed inset-x-0 bottom-0 top-auto m-0 w-full max-w-none max-h-[85dvh] p-0 rounded-t-[28px] bg-surface-raised text-text shadow-sheet overflow-hidden"
  >
    <div class="max-h-[85dvh] flex flex-col pb-safe-2">
      <div
        data-sheet-handle
        class="h-6 shrink-0 flex items-center justify-center touch-none cursor-grab"
        aria-hidden="true"
      >
        <span class="w-8 h-1 rounded-full bg-border-strong"></span>
      </div>
      <div class="min-h-0 shrink overflow-y-auto overscroll-contain">
        <h2
          class="px-5 pt-1 pb-2 text-[13px] font-semibold text-text-secondary truncate"
        >
          {title}
        </h2>
        <div class="flex flex-col px-2 pb-2">
          {#each actions as action (action.id)}
            <button
              type="button"
              title={action.title}
              onclick={() => pick(action.id)}
              class={[
                "h-12 w-full flex items-center gap-4 px-3 rounded-full text-left text-[15px] active:bg-surface-hover",
                action.danger ? "text-danger" : "text-text",
              ]}
            >
              <action.icon
                class={[
                  "w-[18px] h-[18px]",
                  !action.danger && "text-text-secondary",
                ]}
                aria-hidden="true"
              />
              {action.label}
            </button>
          {/each}
        </div>
      </div>
    </div>
  </dialog>
{/if}
