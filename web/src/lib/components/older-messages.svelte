<!-- @component A run of read messages folded into one row of an open thread ("7 older messages"), as tall as a folded message's header, with its separator; a tap shows them as their folded headers. -->
<script lang="ts">
  import ChevronsUpDown from "@lucide/svelte/icons/chevrons-up-down";

  let {
    count,
    onShow,
  }: {
    /** how many messages it holds */
    count: number;
    /** show its messages in its place */
    onShow: () => void;
  } = $props();
</script>

<!-- Laid out as a folded message: on a wide screen 48 tall past a 28 avatar, on a phone its
     header's two lines past a 36 avatar. -->
<button
  type="button"
  onclick={onShow}
  aria-label={`Show ${count} older messages`}
  class="group w-full h-12 flex items-center gap-3 px-3 sm:px-6 border-t border-separator text-left hover:bg-surface-muted transition-colors max-sm:h-auto max-sm:px-4 max-sm:py-3"
>
  <span
    class="w-7 h-7 max-sm:w-9 max-sm:h-9 shrink-0 flex items-center justify-center rounded-full bg-surface-muted text-text-secondary group-hover:bg-surface-hover transition-colors"
  >
    <ChevronsUpDown
      class="w-4 h-4 max-sm:w-[18px] max-sm:h-[18px]"
      aria-hidden="true"
    />
  </span>
  <span
    class="flex-1 min-w-0 flex items-center font-medium text-accent-strong max-sm:min-h-[42px] max-sm:text-sm"
    >{count}
    older messages</span
  >
</button>
