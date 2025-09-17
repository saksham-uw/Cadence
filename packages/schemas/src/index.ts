import { z } from "zod";
export const cmaSchema = z.object({
  title: z.string().max(80),
  tldr: z.string().max(200),
  audience: z.array(z.string()),
  key_points: z.array(z.string().max(160)).min(3).max(5),
  cta: z.string().max(120),
  quotes: z.array(z.object({ id: z.string(), text: z.string(), span: z.tuple([z.number(), z.number()]) }))
});
export type CMA = z.infer<typeof cmaSchema>;
