export type ParsedQuery = {
  raw: string;
  terms: string[];
  exactPhrases: string[];
  excludedTerms: string[];
  orGroups: string[][];
  filters: {
    tags: string[];
    models: string[];
  };
};

export type SearchSuggestionKind = "operator" | "tag" | "model" | "title";

export type SearchSuggestion = {
  value: string;
  label: string;
  kind: SearchSuggestionKind;
};
