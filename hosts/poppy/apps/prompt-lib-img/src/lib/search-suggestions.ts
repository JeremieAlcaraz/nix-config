import type { PromptImage } from "../types/prompt-image";
import type { SearchSuggestion } from "../types/search";

const operatorSuggestions: SearchSuggestion[] = [
  { value: "tag:", label: "Tag filter", kind: "operator" },
  { value: "model:", label: "Model filter", kind: "operator" },
];

function uniqueSorted(values: string[]): string[] {
  return Array.from(new Set(values.filter(Boolean))).sort((a, b) =>
    a.localeCompare(b),
  );
}

function scoreCandidate(candidate: string, token: string): number {
  const c = candidate.toLowerCase();
  const t = token.toLowerCase();
  if (c === t) return 100;
  if (c.startsWith(t)) return 80;
  if (c.includes(t)) return 40;
  return 0;
}

function rankSuggestions(
  suggestions: SearchSuggestion[],
  token: string,
): SearchSuggestion[] {
  return suggestions
    .map((s) => ({
      ...s,
      score: token ? Math.max(scoreCandidate(s.value, token), scoreCandidate(s.label, token)) : 1,
    }))
    .filter((s) => s.score > 0)
    .sort((a, b) => b.score - a.score || a.value.localeCompare(b.value))
    .slice(0, 8)
    .map(({ score: _score, ...s }) => s);
}

export function getSearchSuggestions(
  query: string,
  images: PromptImage[],
): { token: string; suggestions: SearchSuggestion[] } {
  const hasTrailingSpace = query.endsWith(" ");
  const tokens = query.replace(/\s+$/, "").split(/\s+/);
  const rawToken = hasTrailingSpace ? "" : (tokens.at(-1)?.toLowerCase() ?? "");

  const allTags = uniqueSorted(images.flatMap((img) => img.tags));
  const allModels = uniqueSorted(images.map((img) => img.model ?? "").filter(Boolean));

  // Scoped: tag:... or model:...
  if (rawToken.startsWith("tag:")) {
    const partial = rawToken.slice(4);
    return {
      token: rawToken,
      suggestions: rankSuggestions(
        allTags.map((t) => ({ value: `tag:${t}`, label: t, kind: "tag" as const })),
        `tag:${partial}`,
      ),
    };
  }
  if (rawToken.startsWith("model:")) {
    const partial = rawToken.slice(6);
    return {
      token: rawToken,
      suggestions: rankSuggestions(
        allModels.map((m) => ({ value: `model:${m}`, label: m, kind: "model" as const })),
        `model:${partial}`,
      ),
    };
  }

  const generic: SearchSuggestion[] = [
    ...operatorSuggestions,
    ...allTags.map((t): SearchSuggestion => ({ value: t, label: t, kind: "tag" })),
  ];

  return { token: rawToken, suggestions: rankSuggestions(generic, rawToken) };
}

export function applySuggestion(query: string, suggestion: string): string {
  const normalized = query.replace(/\s+$/, "");
  const hasTrailing = query.endsWith(" ");
  const keepOpen = suggestion.endsWith(":");

  if (!normalized) return keepOpen ? suggestion : `${suggestion} `;
  if (hasTrailing) return keepOpen ? `${normalized} ${suggestion}` : `${normalized} ${suggestion} `;

  const parts = normalized.split(/\s+/);
  parts[parts.length - 1] = suggestion;
  const next = parts.join(" ");
  return keepOpen ? next : `${next} `;
}
