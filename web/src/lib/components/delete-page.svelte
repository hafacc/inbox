<!-- @component The /delete page: what deleting the account removes, sign-in, the same confirmation as Settings, and a done state; it never starts the mail app. -->
<script lang="ts" module>
  /** Where the page is: Firebase not answered yet, signed out, signed in, or the account deleted. */
  export type DeleteStage = "loading" | "signedOut" | "signedIn" | "deleted";
</script>

<script lang="ts">
  import Check from "@lucide/svelte/icons/check";
  import Info from "@lucide/svelte/icons/info";
  import LoaderCircle from "@lucide/svelte/icons/loader-circle";
  import { resolve } from "$app/paths";
  import DeleteAccountForm from "./delete-account-form.svelte";
  import GoogleMark from "./google-mark.svelte";
  import Logo from "./logo.svelte";
  import PageHead from "./page-head.svelte";

  let {
    stage,
    email,
    busy,
    error,
    onSignIn,
    onSignOut,
    onDelete,
  }: {
    /** the page's state */
    stage: DeleteStage;
    /** the signed-in Gmail address */
    email: string;
    /** whether a sign-in is under way */
    busy: boolean;
    /** what went wrong with the last sign-in */
    error: string | null;
    /** start Google's sign-in */
    onSignIn: () => void;
    /** sign out as Settings does, to sign in with another account */
    onSignOut: () => Promise<void>;
    /** delete the account; throws when the server couldn't */
    onDelete: () => Promise<void>;
  } = $props();

  // What the server stores, as docs/privacy.md's "Removing your data" lists it.
  const REMOVED = [
    "Your settings, label settings, snooze times and todos",
    "Your todos in latr, which signs in to the same account",
    "Scheduled sends, which are canceled; their drafts stay in Gmail",
    "Push tokens and the conversations notifications point to",
    "Your encryption keys and your published public key",
    "Your @hafa.cc address's forwarding; the name stays reserved for you",
    "Your Google profile and Inbox's access to your Google account",
  ];

  let switching = $state(false);

  async function switchAccount() {
    switching = true;
    try {
      await onSignOut();
    } catch (failure) {
      console.error("sign-out failed", failure);
    } finally {
      switching = false;
    }
  }

  const links: { label: string; href: string }[] = [
    { label: "Inbox", href: resolve("/") },
    { label: "Privacy", href: resolve("/privacy") },
    { label: "Support", href: resolve("/support") },
  ];
</script>

<PageHead
  meta={{
    path: "/delete/",
    title: "Delete your account · Inbox",
    description:
      "Sign in and delete everything Inbox's server stores for you. Your mail stays in Gmail.",
  }}
/>

<div class="min-h-dvh flex flex-col items-center">
  <main
    class="flex-1 w-full flex flex-col items-center justify-center px-safe-4 pt-safe-12 pb-safe-12"
  >
    <div class="w-full max-w-[440px] flex flex-col items-center">
      {#if stage === "deleted"}
        <span
          class="w-14 h-14 rounded-full bg-accent text-on-accent flex items-center justify-center"
          aria-hidden="true"
        >
          <Check class="w-7 h-7" />
        </span>
      {:else}
        <Logo size="w-14 h-14" />
      {/if}
      <h1
        class="mt-5 text-[28px] leading-9 font-semibold tracking-[-0.02em] text-center"
      >
        {stage === "deleted" ? "Account deleted" : "Delete your Inbox account"}
      </h1>

      {#if stage === "deleted"}
        <p
          role="status"
          class="mt-2 text-base leading-6 text-text-secondary text-center"
        >
          Everything Inbox kept for you is gone, and this browser is signed out
          and cleared. Your mail is still in Gmail.
        </p>
      {:else}
        <p class="mt-2 text-base leading-6 text-text-secondary text-center">
          Sign in to delete everything Inbox's server stores for you, without
          opening the app. It happens at once and can't be undone.
        </p>

        <section
          aria-labelledby="removed-title"
          class="mt-6 w-full rounded-[20px] border border-border bg-surface px-4 py-2"
        >
          <h2
            id="removed-title"
            class="h-9 flex items-center text-[13px] font-semibold text-text-secondary"
          >
            Deleting removes
          </h2>
          <ul>
            {#each REMOVED as item (item)}
              <li class="py-2 border-t border-separator text-[14px] leading-5">
                {item}
              </li>
            {/each}
          </ul>
        </section>

        <div
          role="note"
          class="mt-4 w-full flex gap-2.5 px-3.5 py-3 rounded-[20px] bg-surface-muted text-[13px] leading-5 text-text-secondary"
        >
          <Info class="w-4 h-4 mt-0.5 shrink-0" aria-hidden="true" />
          <span>
            Your mail is never deleted: it stays in Gmail, and snoozed threads
            are already in your inbox.
          </span>
        </div>

        {#if stage === "loading"}
          <div
            class="mt-6 h-12 flex items-center"
            role="status"
            aria-label="Loading"
          >
            <LoaderCircle
              class="w-6 h-6 text-muted animate-spin"
              aria-hidden="true"
            />
          </div>
        {:else if stage === "signedOut"}
          <button
            type="button"
            onclick={onSignIn}
            disabled={busy}
            class="mt-6 w-full h-12 flex items-center justify-center gap-3 rounded-full border border-border-strong bg-surface text-[15px] font-semibold shadow-pill hover:bg-surface-hover transition-colors disabled:opacity-60"
          >
            {#if busy}
              <LoaderCircle
                class="w-[18px] h-[18px] animate-spin"
                aria-hidden="true"
              />
            {:else}
              <GoogleMark />
            {/if}
            Sign in with Google
          </button>
          {#if error}
            <p role="alert" class="mt-3 text-[13px] text-danger text-center">
              {error}
            </p>
          {/if}
          <p class="mt-3 text-[13px] leading-5 text-text-secondary text-center">
            Google will say this app isn't verified: choose
            <strong class="font-semibold text-text">Advanced</strong>, then
            continue.
          </p>
        {:else}
          <section
            aria-labelledby="confirm-title"
            class="mt-6 w-full rounded-panel bg-surface shadow-card px-4 pt-3.5 pb-4"
          >
            <h2 id="confirm-title" class="text-sm font-semibold">
              Delete account
            </h2>
            <p class="mt-1 text-[13px] text-text-secondary">
              Signed in as
              <strong class="font-semibold text-text">{email}</strong>.
              <button
                type="button"
                onclick={() => void switchAccount()}
                disabled={switching}
                class="text-accent-strong font-semibold hover:underline disabled:opacity-60"
              >
                {switching ? "Signing out…" : "Use another account"}
              </button>
            </p>
            <DeleteAccountForm {onDelete} />
          </section>
        {/if}
      {/if}

      <nav
        aria-label="About Inbox"
        class="mt-3 flex flex-wrap justify-center gap-x-4 text-[13px] text-text-secondary"
      >
        {#each links as link (link.label)}
          <a
            href={link.href}
            class="min-h-12 inline-flex items-center hover:text-text hover:underline"
          >
            {link.label}
          </a>
        {/each}
      </nav>
    </div>
  </main>
</div>
