<!-- @component A small note, shown only on Android, inviting the visitor to the Android app's beta, whose steps it opens; closing it hides it on this device. -->
<script lang="ts">
  import Smartphone from "@lucide/svelte/icons/smartphone";
  import X from "@lucide/svelte/icons/x";
  import { onMount } from "svelte";
  import {
    androidBetaDismissed,
    BETA_HASH,
    onAndroid,
    openBetaSteps,
  } from "../android-beta.svelte";

  /** Extra classes for spacing where it sits. */
  let { class: className = "" }: { class?: string } = $props();

  // Set after mount, so the prerendered page never shows it.
  let android = $state(false);
  onMount(() => {
    android = onAndroid();
  });
</script>

{#if android && !androidBetaDismissed.value}
  <div
    role="note"
    class={[
      "w-full flex items-center gap-2.5 pl-3.5 pr-1.5 py-1.5 rounded-[20px] bg-surface-muted text-[13px] leading-5 text-text-secondary animate-fade-in",
      className,
    ]}
  >
    <Smartphone class="w-4 h-4 shrink-0" aria-hidden="true" />
    <a
      href={BETA_HASH}
      onclick={openBetaSteps}
      class="flex-1 min-w-0 py-1.5 hover:text-text hover:underline"
    >
      Try the Android app:
      <span class="font-semibold text-text">join the beta</span>
    </a>
    <button
      type="button"
      onclick={() => androidBetaDismissed.set(true)}
      aria-label="Hide the Android beta note"
      class="shrink-0 w-8 h-8 flex items-center justify-center rounded-full hover:bg-surface-hover hover:text-text transition-colors"
    >
      <X class="w-4 h-4" aria-hidden="true" />
    </button>
  </div>
{/if}
