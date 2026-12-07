<!-- @component A public page's title, description, canonical URL and link-preview tags, in the prerendered HTML. -->
<script lang="ts">
  import { type PageMeta, SITE_NAME, SITE_URL } from "../site";

  /** What the page says about itself. */
  let { meta }: { meta: PageMeta } = $props();

  const url = $derived(`${SITE_URL}${meta.path}`);
  const image = `${SITE_URL}/og.png`;
</script>

<svelte:head>
  <title>{meta.title}</title>
  <meta name="description" content={meta.description}>
  <link rel="canonical" href={url}>
  <meta property="og:type" content="website">
  <meta property="og:url" content={url}>
  <meta property="og:site_name" content={SITE_NAME}>
  <meta property="og:title" content={meta.title}>
  <meta property="og:description" content={meta.description}>
  <meta property="og:image" content={image}>
  <meta property="og:image:width" content="1200">
  <meta property="og:image:height" content="630">
  <meta
    property="og:image:alt"
    content="The Inbox logo, name and tagline, Email &amp; Todos"
  >
  <meta property="og:locale" content="en_US">
  <meta name="twitter:card" content="summary_large_image">
  <meta name="twitter:title" content={meta.title}>
  <meta name="twitter:description" content={meta.description}>
  <meta name="twitter:image" content={image}>
</svelte:head>
