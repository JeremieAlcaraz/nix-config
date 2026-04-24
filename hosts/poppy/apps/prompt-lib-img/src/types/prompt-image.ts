export type RefImage = {
  id: string;
  storageKey: string;
  url: string;
  thumbnailUrl: string;
  originalName: string;
};

export type PromptImage = {
  id: string;

  // Storage
  assetFamily: "stored_object";
  sourceType: "garage";
  storageKey: string;
  previewKey: string;
  thumbnailKey: string;
  url: string;
  thumbnailUrl: string;
  format: "webp" | "png" | "jpeg";
  width: number;
  height: number;
  sizeBytes: number;
  dominantColor: string;

  // Prompt AI
  prompt: string;
  negativePrompt?: string;
  model?: string;

  // Reference images
  refImages: RefImage[];

  // Metadata
  title: string;
  tags: string[];
  createdAt: string;
  favorited?: boolean;
};

export type Manifest = {
  version: 1;
  updatedAt: string;
  items: PromptImage[];
};
