<!-- @component The privacy policy, docs/privacy.md, as a page anyone can open without signing in. -->
<script lang="ts">
  import DocPage from "../../lib/components/doc-page.svelte";
  import type { PageProps } from "./$types";

  let { data }: PageProps = $props();
</script>

<DocPage
  title="Privacy"
  path="/privacy/"
  description="What Inbox reads from your Google account, what its server stores, and how to delete it."
  html={data.html}
/>
