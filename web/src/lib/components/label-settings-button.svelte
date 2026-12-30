<!-- @component A button that opens one label's settings in a popover; from the Labels settings page (`inList`), only what its row lacks. -->
<script lang="ts">
  import Settings2 from "@lucide/svelte/icons/settings-2";
  import { cubicOut } from "svelte/easing";
  import { prefersReducedMotion } from "svelte/motion";
  import { scale } from "svelte/transition";
  import type { GmailLabel } from "../gmail/types";
  import LabelSettings from "./label-settings.svelte";
  import { popover } from "./popover";

  let {
    label,
    name,
    inList = false,
  }: {
    /** the label */
    label: GmailLabel;
    /** its name as shown */
    name: string;
    /** whether it sits in a row of the Labels settings page, which has the name and switches */
    inList?: boolean;
  } = $props();

  let open = $state(false);
  let above = $state(false);
  const motion = $derived(prefersReducedMotion.current ? 0 : 150);
</script>

<div class="relative">
  <button
    type="button"
    aria-haspopup="dialog"
    aria-expanded={open}
    aria-label={`${name} settings`}
    title="Label settings"
    onclick={() => (open = !open)}
    class="hit-target w-8 h-8 shrink-0 flex items-center justify-center rounded-full text-text-secondary hover:bg-surface-hover hover:text-text transition-colors"
  >
    <Settings2 class="w-4 h-4" aria-hidden="true" />
  </button>
  {#if open}
    <div
      role="dialog"
      aria-label={`${name} settings`}
      {@attach popover({
        onClose: () => (open = false),
        onPlace: (value) => (above = value),
        fit: true,
      })}
      transition:scale={{ duration: motion, start: 0.96, easing: cubicOut }}
      class={[
        "absolute right-0 z-30 w-[300px] p-3 overflow-y-auto overscroll-contain rounded-raised bg-surface-raised shadow-pop",
        above
          ? "bottom-full mb-2 origin-bottom-right"
          : "top-full mt-2 origin-top-right",
      ]}
    >
      <LabelSettings {label} naming={!inList} switches={!inList} />
    </div>
  {/if}
</div>
