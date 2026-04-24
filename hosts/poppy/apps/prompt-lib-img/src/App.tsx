import { type DragEvent, useCallback, useEffect, useMemo, useRef, useState } from "react";
import { Plus } from "lucide-react";
import { useImages } from "./hooks/useImages";
import { useSearch } from "./hooks/useSearch";
import { SearchBar } from "./components/SearchBar";
import { FilterBar } from "./components/FilterBar";
import { ImageGrid } from "./components/ImageGrid";
import { DropZoneOverlay } from "./components/DropZoneOverlay";
import { UploadPanel } from "./components/UploadPanel";
import { PromptModal } from "./components/PromptModal";
import { useUIStore } from "./store/ui-store";

export default function App() {
  const { images, isLoading, isMutating, error, refresh, upload, removeImage } = useImages();
  const { results } = useSearch(images);
  const { uploadOpen, setUploadOpen } = useUIStore();
  const [isDraggingOver, setIsDraggingOver] = useState(false);
  const dragCounter = useRef(0);

  const allTags = useMemo(
    () => Array.from(new Set(images.flatMap((img) => img.tags))).sort(),
    [images],
  );

  // --- Drag global ---
  const handleDragEnter = useCallback((e: DragEvent) => {
    e.preventDefault();
    if (e.dataTransfer.types.includes("Files")) {
      dragCounter.current++;
      setIsDraggingOver(true);
    }
  }, []);

  const handleDragLeave = useCallback((e: DragEvent) => {
    e.preventDefault();
    dragCounter.current--;
    if (dragCounter.current <= 0) {
      dragCounter.current = 0;
      setIsDraggingOver(false);
    }
  }, []);

  const handleDragOver = useCallback((e: DragEvent) => {
    e.preventDefault();
    if (e.dataTransfer.types.includes("Files")) {
      e.dataTransfer.dropEffect = "copy";
    }
  }, []);

  const handleDrop = useCallback((e: DragEvent) => {
    e.preventDefault();
    dragCounter.current = 0;
    setIsDraggingOver(false);

    const files = Array.from(e.dataTransfer.files);
    if (files.length === 0) return;

    // If it's an image, open upload panel with it pre-filled
    const imageFile = files.find((f) => f.type.startsWith("image/"));
    if (imageFile) {
      setUploadOpen(true);
    }
  }, [setUploadOpen]);

  // --- Paste from clipboard ---
  useEffect(() => {
    function handlePaste(e: ClipboardEvent) {
      const target = e.target as HTMLElement;
      if (target.tagName === "INPUT" || target.tagName === "TEXTAREA" || target.isContentEditable) return;

      const items = Array.from(e.clipboardData?.items ?? []);
      const file = items.find((item) => item.kind === "file" && item.type.startsWith("image/"))?.getAsFile();
      if (file) {
        e.preventDefault();
        setUploadOpen(true);
      }
    }
    window.addEventListener("paste", handlePaste);
    return () => window.removeEventListener("paste", handlePaste);
  }, [setUploadOpen]);

  return (
    <div
      className="min-h-screen flex flex-col font-sans selection:bg-orange-200 selection:text-orange-900"
      onDragEnter={handleDragEnter}
      onDragLeave={handleDragLeave}
      onDragOver={handleDragOver}
      onDrop={handleDrop}
    >
      {/* Sticky header */}
      <header className="w-full pt-6 pb-2 px-4 flex flex-col items-center sticky top-0 z-30 bg-gradient-to-b from-[#f5f5f3] via-[#f5f5f3] to-[#f5f5f3]/90 backdrop-blur-md">
        <SearchBar images={images} />
        <FilterBar images={images} resultsCount={results.length} />
      </header>

      {/* Main */}
      <main className="flex-1 w-full relative z-0">
        {isLoading ? (
          <div className="flex items-center justify-center py-32">
            <div className="h-8 w-8 animate-spin rounded-full border-2 border-stone-300 border-t-stone-900" />
          </div>
        ) : error ? (
          <div className="flex flex-col items-center justify-center py-32 gap-4">
            <p className="text-red-500 text-sm">{error}</p>
            <button onClick={refresh} className="text-sm text-stone-500 hover:text-stone-700 underline">
              Retry
            </button>
          </div>
        ) : (
          <ImageGrid images={results} />
        )}
      </main>

      {/* Add image FAB */}
      <button
        onClick={() => setUploadOpen(true)}
        className="fixed bottom-6 right-6 z-20 inline-flex items-center gap-2 rounded-2xl bg-stone-900 px-5 py-3 text-sm font-medium text-white shadow-lg hover:bg-stone-800 transition-all hover:shadow-xl"
      >
        <Plus className="h-4 w-4" />
        Add image
      </button>

      {/* Drag overlay */}
      {isDraggingOver && <DropZoneOverlay />}

      {/* Modal */}
      <PromptModal onDelete={removeImage} isDeleting={isMutating} />

      {/* Upload panel */}
      {uploadOpen && (
        <UploadPanel
          onUpload={upload}
          isUploading={isMutating}
          tagSuggestions={allTags}
          allTags={allTags}
        />
      )}
    </div>
  );
}
