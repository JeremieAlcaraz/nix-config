import { useEffect, useState } from "react";

export function useModels() {
  const [models, setModels] = useState<string[]>([]);

  useEffect(() => {
    async function fetchModels() {
      try {
        const res = await fetch("/api/models");
        if (!res.ok) return;
        const data = (await res.json()) as { models: string[] };
        setModels(data.models);
      } catch {
        // non-critical, ignore
      }
    }
    fetchModels();
  }, []);

  async function addModel(name: string): Promise<void> {
    const res = await fetch("/api/models", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ name }),
    });
    if (!res.ok) throw new Error("Failed to save model");
    setModels((prev) => [name, ...prev.filter((m) => m !== name)]);
  }

  return { models, addModel };
}
