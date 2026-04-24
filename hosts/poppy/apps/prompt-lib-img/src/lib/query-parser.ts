import type { ParsedQuery } from "../types/search";

export function parseQuery(rawQuery: string): ParsedQuery {
  const raw = rawQuery.trim();
  const terms: string[] = [];
  const exactPhrases: string[] = [];
  const excludedTerms: string[] = [];
  const orGroups: string[][] = [];
  const filters: ParsedQuery["filters"] = { tags: [], models: [] };

  if (!raw) return { raw, terms, exactPhrases, excludedTerms, orGroups, filters };

  let remaining = raw;
  const exactRegex = /"([^"]+)"/g;
  let match;
  while ((match = exactRegex.exec(remaining)) !== null) {
    exactPhrases.push(match[1].toLowerCase());
  }
  remaining = remaining.replace(exactRegex, " ");

  const rawTokens = remaining.split(/\s+/).filter(Boolean);
  const tokens: string[] = [];

  for (let i = 0; i < rawTokens.length; i++) {
    const norm = rawTokens[i].toUpperCase();
    if (rawTokens[i] === "|" || rawTokens[i] === "||" || norm === "OR") {
      if (tokens.length > 0 && i + 1 < rawTokens.length) {
        const prev = tokens.pop()!;
        const next = rawTokens[i + 1];
        orGroups.push([prev.toLowerCase(), next.toLowerCase()]);
        i++;
      }
    } else if (norm === "AND") {
      continue;
    } else {
      tokens.push(rawTokens[i]);
    }
  }

  for (const token of tokens) {
    const lower = token.toLowerCase();
    if (lower.startsWith("-")) {
      excludedTerms.push(lower.slice(1));
    } else if (lower.startsWith("tag:")) {
      filters.tags.push(lower.slice(4));
    } else if (lower.startsWith("model:")) {
      filters.models.push(lower.slice(6));
    } else {
      terms.push(lower);
    }
  }

  return { raw, terms, exactPhrases, excludedTerms, orGroups, filters };
}
