<!-- @component for phone-actions.spec.ts: a row whose long press selects it, wired as a thread's row wires its `RowSwipe`. -->
<script lang="ts">
  import { RowSwipe } from "./row-swipe.svelte";

  let { onHold, onClick }: { onHold: () => void; onClick: () => void } =
    $props();

  const swipe = new RowSwipe<"done">(
    () => ({ start: null, end: null }),
    () => {},
    () => onHold(),
  );
</script>

<!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
<!-- biome-ignore lint/a11y: a stand-in row for a spec, pressed only by its events -->
<div
  data-row
  onpointerdown={swipe.down}
  onpointermove={swipe.move}
  onpointerup={swipe.up}
  onpointercancel={swipe.cancel}
  onclickcapture={swipe.clickCapture}
  onclick={onClick}
></div>
