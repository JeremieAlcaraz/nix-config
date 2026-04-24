import { Upload } from "lucide-react";

export function DropZoneOverlay() {
  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-stone-900/60 backdrop-blur-sm pointer-events-none">
      <div className="flex flex-col items-center gap-4 rounded-3xl border-2 border-dashed border-white/40 bg-white/10 px-16 py-20 text-white">
        <div className="flex h-16 w-16 items-center justify-center rounded-2xl bg-white/20 backdrop-blur">
          <Upload className="h-7 w-7" />
        </div>
        <p className="text-lg font-medium">Drop images to upload</p>
      </div>
    </div>
  );
}
