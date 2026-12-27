import { expect, test } from "bun:test";
import { imageMarkdown, imagePieces } from "./markdown-edit";

test("image reference uses the name without extension as alt", () => {
  expect(imageMarkdown("photo [1].jpg", "abc@inbox")).toBe(
    "![photo 1](cid:abc@inbox)",
  );
});

test("image pieces split words from inline images", () => {
  expect(
    imagePieces(
      "see ![a](cid:1@inbox)![](CID:2@inbox) and ![no](https://x.example)",
    ),
  ).toEqual([
    { kind: "words", text: "see " },
    { kind: "image", alt: "a", contentId: "1@inbox" },
    { kind: "image", alt: "", contentId: "2@inbox" },
    { kind: "words", text: " and ![no](https://x.example)" },
  ]);
  expect(imagePieces("")).toEqual([]);
});
