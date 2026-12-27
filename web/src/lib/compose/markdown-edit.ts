/** Formatting the composer's toolbar and shortcuts apply. */
export type FormatCommand = "bold" | "italic" | "link";

/** The reference to an inline image the body holds. */
export function imageMarkdown(filename: string, contentId: string): string {
  const alt = filename.replace(/[[\]\\]/g, "").replace(/\.[^.]+$/, "");
  return `![${alt}](cid:${contentId})`;
}

const IMAGE_REFERENCE = /!\[([^\]\n]*)\]\(cid:([^\s()]+)\)/gi;

/** a piece of a line of the body: words, or an inline image the editor shows as the image. */
export type ImagePiece =
  | { kind: "words"; text: string }
  | { kind: "image"; alt: string; contentId: string };

/** cut `text` into words and the inline images (`![alt](cid:id)`) among them, in order. */
export function imagePieces(text: string): ImagePiece[] {
  const pieces: ImagePiece[] = [];
  let at = 0;
  for (const match of text.matchAll(IMAGE_REFERENCE)) {
    if (match.index > at) {
      pieces.push({ kind: "words", text: text.slice(at, match.index) });
    }
    pieces.push({ kind: "image", alt: match[1]!, contentId: match[2]! });
    at = match.index + match[0].length;
  }
  if (at < text.length) pieces.push({ kind: "words", text: text.slice(at) });
  return pieces;
}
