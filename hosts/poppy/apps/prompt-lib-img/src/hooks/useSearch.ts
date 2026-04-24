import { useMemo } from "react";
import { searchImages } from "../lib/search-engine";
import type { PromptImage } from "../types/prompt-image";
import { useUIStore } from "../store/ui-store";

export function useSearch(images: PromptImage[]) {
  const searchQuery = useUIStore((s) => s.searchQuery);
  const activeTag = useUIStore((s) => s.activeTag);

  const results = useMemo(() => {
    let q = searchQuery;
    if (activeTag) {
      q = q ? `${q} tag:${activeTag}` : `tag:${activeTag}`;
    }
    return searchImages(q, images);
  }, [images, searchQuery, activeTag]);

  return { results };
}
