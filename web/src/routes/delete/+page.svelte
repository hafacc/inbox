<!-- @component Delete the account without opening the app: sign in, confirm, and the server's `deleteAccount` runs as from Settings. -->
<script lang="ts">
  import { onMount } from "svelte";
  import { AuthState } from "../../lib/auth.svelte";
  import DeletePage from "../../lib/components/delete-page.svelte";
  import { clearDeviceData } from "../../lib/device-data";
  import { preloadIdentityServices } from "../../lib/google-identity";
  import { forgetPushToken } from "../../lib/notifications.svelte";

  const auth = new AuthState();
  let deleted = $state(false);
  const stage = $derived(deleted ? "deleted" : auth.status);

  onMount(preloadIdentityServices);

  // The app's sign-out; with no mail app here, only the push token needs dropping first.
  async function signOut() {
    const uid = auth.user?.uid;
    await auth.signOutAndClear(async () => {
      if (uid !== undefined) await forgetPushToken(uid);
    });
  }

  // As the app's own deletion, but with no mail state to stop first and no reload after.
  async function deleteAccount() {
    await auth.deleteAccount();
    deleted = true;
    await auth.signOut().catch(() => {});
    await clearDeviceData("everything");
  }
</script>

<DeletePage
  {stage}
  email={auth.email}
  busy={auth.busy}
  error={auth.error}
  onSignIn={auth.signIn}
  onSignOut={signOut}
  onDelete={deleteAccount}
/>
