<!-- @component The two steps to join the Android app's beta on Google Play, in a dialog; opened by the "Android beta" links and by loading the page with `#beta`. -->
<script lang="ts">
  import { onMount } from "svelte";
  import { goto } from "$app/navigation";
  import { BETA_HASH, betaSteps } from "../android-beta.svelte";
  import { BETA_GROUP_URL, PLAY_TESTING_URL } from "../project-links";

  let dialog: HTMLDialogElement;

  onMount(() => {
    function fromHash() {
      if (location.hash === BETA_HASH) betaSteps.open = true;
    }
    fromHash();
    window.addEventListener("hashchange", fromHash);
    return () => window.removeEventListener("hashchange", fromHash);
  });

  $effect(() => {
    if (betaSteps.open && !dialog.open) dialog.showModal();
    else if (!betaSteps.open && dialog.open) dialog.close();
  });

  function close() {
    betaSteps.open = false;
    // The page without its hash, so a reload doesn't reopen the steps.
    if (location.hash === BETA_HASH) {
      const url = new URL(location.href);
      url.hash = "";
      void goto(url, { shallow: true, replace: true, state: {} });
    }
  }
</script>

<!-- biome-ignore lint/a11y/useKeyWithClickEvents: a click on the backdrop closes it; Esc already does natively -->
<dialog
  bind:this={dialog}
  id="beta"
  aria-labelledby="beta-dialog-title"
  oncancel={(event) => {
    event.preventDefault();
    close();
  }}
  onclick={(event) => {
    if (event.target === dialog) close();
  }}
  class="m-auto w-[400px] max-w-[calc(100vw-32px)] rounded-[28px] bg-surface text-text shadow-dialog p-6"
>
  <h2 id="beta-dialog-title" class="text-lg font-semibold tracking-[-0.01em]">
    Join the Android beta
  </h2>
  <p class="mt-2 text-sm leading-5 text-text-secondary">
    Inbox for Android is in testing on Google Play. Anyone can join, from a
    phone or a computer.
  </p>
  <ol class="mt-4 flex flex-col gap-3 text-sm leading-5">
    <li class="flex gap-3">
      <span
        class="w-6 h-6 shrink-0 flex items-center justify-center rounded-full bg-surface-muted text-[13px] font-semibold"
        aria-hidden="true"
        >1</span
      >
      <span>
        Join the
        <a
          href={BETA_GROUP_URL}
          target="_blank"
          rel="noopener noreferrer"
          class="font-semibold text-accent-strong underline"
          >hafa-beta group</a
        >
        with the Google account you use on Play. One group covers every hafa
        app.
      </span>
    </li>
    <li class="flex gap-3">
      <span
        class="w-6 h-6 shrink-0 flex items-center justify-center rounded-full bg-surface-muted text-[13px] font-semibold"
        aria-hidden="true"
        >2</span
      >
      <span>
        Open
        <a
          href={PLAY_TESTING_URL}
          target="_blank"
          rel="noopener noreferrer"
          class="font-semibold text-accent-strong underline"
          >Inbox's testing page</a
        >, tap <strong class="font-semibold">Become a tester</strong>, then
        install from the Play Store link there.
      </span>
    </li>
  </ol>
  <div class="mt-6 flex justify-end">
    <button
      type="button"
      onclick={close}
      class="h-12 px-5 rounded-full text-sm font-semibold hover:bg-surface-hover"
    >
      Close
    </button>
  </div>
</dialog>
