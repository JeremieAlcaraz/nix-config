import MiniSearch from "minisearch";
import type { PromptImage } from "../types/prompt-image";
import { parseQuery } from "./query-parser";

function createIndex() {
  return new MiniSearch<PromptImage>({
    fields: ["title", "prompt", "negativePrompt", "model", "tags"],
    storeFields: ["id"],
    searchOptions: {
      boost: { prompt: 3, tags: 2, title: 2, model: 1 },
      prefix: true,
      fuzzy: 0.2,
    },
    extractField: (doc, field) => {
      if (field === "tags") return doc.tags.join(" ");
      const val = (doc as unknown as Record<string, unknown>)[field];
      return typeof val === "string" ? val : "";
    },
  });
}

export function searchImages(rawQuery: string, images: PromptImage[]): PromptImage[] {
  if (!rawQuery.trim()) return images;

  const query = parseQuery(rawQuery);
  const index = createIndex();
  index.addAll(images);

  let results = [...images];

  // Full-text
  if (query.terms.length > 0) {
    const hits = index.search(query.terms.join(" "));
    const ids = new Set(hits.map((h) => h.id));
    results = results.filter((img) => ids.has(img.id));
  }

  // Exact phrases
  for (const phrase of query.exactPhrases) {
    results = results.filter(
      (img) =>
        img.prompt.toLowerCase().includes(phrase) ||
        img.title.toLowerCase().includes(phrase),
    );
  }

  // Excluded terms
  for (const term of query.excludedTerms) {
    results = results.filter(
      (img) =>
        !img.prompt.toLowerCase().includes(term) &&
        !img.tags.some((t) => t.toLowerCase().includes(term)),
    );
  }

  // OR groups
  for (const group of query.orGroups) {
    results = results.filter((img) => {
      const text = `${img.prompt} ${img.tags.join(" ")} ${img.title}`.toLowerCase();
      return group.some((term) => text.includes(term));
    });
  }

  // tag: filter
  for (const tag of query.filters.tags) {
    results = results.filter((img) =>
      img.tags.some((t) => t.toLowerCase() === tag),
    );
  }

  // model: filter
  for (const model of query.filters.models) {
    results = results.filter((img) =>
      img.model?.toLowerCase().includes(model),
    );
  }

  return results;
}
