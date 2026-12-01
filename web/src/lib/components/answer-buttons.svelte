<!-- @component The answer buttons at the bottom of an open thread: Reply, Reply all (when the last message reached more than one other person) and Forward, each opening the full composer. They share the row's width equally, its edges lined up with the messages' card at phone width and with the messages' content on the wide web. -->
<script lang="ts">
  import Forward from "@lucide/svelte/icons/forward";
  import Reply from "@lucide/svelte/icons/reply";
  import ReplyAll from "@lucide/svelte/icons/reply-all";
  import { getComposeHub } from "../compose/compose-hub.svelte";
  import { keyTitle } from "../shortcuts";
  import type { ThreadDetail } from "../thread-detail";

  let {
    detail,
  }: {
    /** the open thread */
    detail: ThreadDetail;
  } = $props();

  const hub = getComposeHub();
  const replyAll = $derived(hub.offersReplyAll(detail));

  // A label too long to sit beside its icon goes under it, wrapping at spaces, rather than overflowing.
  const answerButton =
    "min-w-0 min-h-10 max-sm:min-h-12 py-1.5 flex flex-wrap content-center items-center justify-center gap-x-2 max-sm:gap-x-1.5 gap-y-0.5 px-2 rounded-[20px] max-sm:rounded-3xl text-center border border-border text-[13px] max-sm:text-sm font-medium text-text-secondary max-sm:text-text max-sm:bg-surface hover:bg-surface-hover hover:text-text transition-colors";
  // On a phone the icons keep the quieter color beside the words, as on Android.
  const answerIcon =
    "shrink-0 w-4 h-4 max-sm:w-[18px] max-sm:h-[18px] max-sm:text-text-secondary";
</script>

<div
  class="px-1 sm:px-6 pt-2 pb-5 max-sm:pt-4 max-sm:pb-3 grid grid-flow-col auto-cols-fr gap-2"
>
  <button
    type="button"
    title={keyTitle("Reply", "r", hub.settings.shortcuts)}
    onclick={() => hub.answer("reply")}
    class={answerButton}
  >
    <Reply class={answerIcon} aria-hidden="true" />
    Reply
  </button>
  {#if replyAll}
    <button
      type="button"
      title={keyTitle("Reply all", "a", hub.settings.shortcuts)}
      onclick={() => hub.answer("replyAll")}
      class={answerButton}
    >
      <ReplyAll class={answerIcon} aria-hidden="true" />
      Reply all
    </button>
  {/if}
  <button
    type="button"
    title={keyTitle("Forward", "f", hub.settings.shortcuts)}
    onclick={() => hub.answer("forward")}
    class={answerButton}
  >
    <Forward class={answerIcon} aria-hidden="true" />
    Forward
  </button>
</div>
