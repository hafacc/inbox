<script lang="ts">
  import LoaderCircle from "@lucide/svelte/icons/loader-circle";
  import { resolve } from "$app/paths";
  import { AuthState, setAuthState } from "../lib/auth.svelte";
  import BetaDialog from "../lib/components/beta-dialog.svelte";
  import MailApp from "../lib/components/mail-app.svelte";
  import PageHead from "../lib/components/page-head.svelte";
  import SignIn from "../lib/components/sign-in.svelte";
  import { PLAY_TESTING_URL } from "../lib/project-links";
  import { PwaState, setPwaState } from "../lib/pwa.svelte";
  import {
    HOME_META,
    SITE_JSON_LD,
    SITE_SUMMARY,
    SITE_TAGLINE,
  } from "../lib/site";

  // Here, not in the layout, so the pages beside the app (/delete, /privacy) never install the offline worker.
  setPwaState(new PwaState());
  const auth = setAuthState(new AuthState());

  // The closing tag is split so it cannot end this block.
  const jsonLd = `<script type="application/ld+json">${JSON.stringify(SITE_JSON_LD)}</${"script"}>`;
</script>

<PageHead meta={HOME_META} />
<svelte:head> {@html jsonLd} </svelte:head>

<!-- The prerendered page is only a spinner until sign-in resolves, so without JavaScript this says what the app is. -->
<noscript>
  <main class="fixed inset-0 z-10 overflow-auto bg-bg px-4 py-16">
    <div class="mx-auto max-w-[560px]">
      <h1 class="text-[28px] leading-9 font-semibold">Inbox</h1>
      <p class="mt-2 text-base leading-6 text-text-secondary">{SITE_TAGLINE}</p>
      <p class="mt-3">{SITE_SUMMARY}</p>
      <p class="mt-3">Inbox needs JavaScript.</p>
      <p class="mt-3 flex gap-4">
        <a href={resolve("/privacy")} class="text-accent-strong underline"
          >Privacy</a
        >
        <a href={resolve("/support")} class="text-accent-strong underline"
          >Support</a
        >
        <a href={PLAY_TESTING_URL} class="text-accent-strong underline"
          >Android beta</a
        >
      </p>
    </div>
  </main>
</noscript>

<BetaDialog />

{#if auth.status === "signedOut"}
  <SignIn />
{:else if auth.status === "signedIn" && auth.user}
  {#key auth.user.uid}
    <svelte:boundary
      onerror={(error) => console.error("the app stopped", error)}
    >
      <MailApp uid={auth.user.uid} />
      {#snippet failed()}
        <div
          class="fixed inset-0 flex flex-col items-center justify-center gap-4 px-6 text-center"
          role="alert"
        >
          <p class="text-[15px]">Something went wrong.</p>
          <button
            type="button"
            onclick={() => location.reload()}
            class="h-10 px-5 rounded-full bg-accent text-on-accent text-sm font-semibold hover:bg-accent-strong transition-colors"
          >
            Reload
          </button>
        </div>
      {/snippet}
    </svelte:boundary>
  {/key}
{:else}
  <div
    class="fixed inset-0 flex items-center justify-center animate-appear-late"
    role="status"
    aria-label="Loading"
  >
    <LoaderCircle class="w-7 h-7 text-muted animate-spin" aria-hidden="true" />
  </div>
{/if}
