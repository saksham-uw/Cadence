"use client";

import { Button } from "@/components/ui/button";
import { toast } from "sonner";

export default function Demo() {
  return (
    <div className="p-8 space-y-4">
      <h1 className="text-2xl font-semibold">shadcn/ui is live</h1>
      <Button onClick={() => toast("It works")}>
        Test toast
      </Button>
    </div>
  );
}
