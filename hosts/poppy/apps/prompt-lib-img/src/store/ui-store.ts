import { create } from "zustand";
import type { PromptImage } from "../types/prompt-image";

type UIStore = {
  selectedImage: PromptImage | null;
  setSelectedImage: (image: PromptImage | null) => void;
  uploadOpen: boolean;
  setUploadOpen: (open: boolean) => void;
  // kept as `query` to match inspiration pattern used in SearchBar
  query: string;
  setQuery: (q: string) => void;
  // alias used by useSearch
  searchQuery: string;
  activeTag: string | null;
  setActiveTag: (tag: string | null) => void;
};

export const useUIStore = create<UIStore>((set) => ({
  selectedImage: null,
  setSelectedImage: (image) => set({ selectedImage: image }),
  uploadOpen: false,
  setUploadOpen: (open) => set({ uploadOpen: open }),
  query: "",
  setQuery: (q) => set({ query: q, searchQuery: q }),
  searchQuery: "",
  activeTag: null,
  setActiveTag: (tag) => set({ activeTag: tag }),
}));
