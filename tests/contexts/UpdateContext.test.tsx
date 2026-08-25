import { act, renderHook } from "@testing-library/react";
import type { ReactNode } from "react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const { checkForUpdateMock } = vi.hoisted(() => ({
  checkForUpdateMock: vi.fn(),
}));

vi.mock("@/lib/updater", () => ({
  checkForUpdate: checkForUpdateMock,
}));

import { UpdateProvider, useUpdate } from "@/contexts/UpdateContext";

function wrapper({ children }: { children: ReactNode }) {
  return <UpdateProvider>{children}</UpdateProvider>;
}

describe("UpdateProvider in the Codex display build", () => {
  beforeEach(() => {
    vi.useFakeTimers();
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it("never invokes the official full-package updater", async () => {
    const { result } = renderHook(() => useUpdate(), { wrapper });

    await act(async () => {
      vi.advanceTimersByTime(2_000);
      expect(await result.current.checkUpdate()).toBe(false);
    });

    expect(checkForUpdateMock).not.toHaveBeenCalled();
    expect(result.current.hasUpdate).toBe(false);
    expect(result.current.updateInfo).toBeNull();
    expect(result.current.error).toBeNull();
  });
});
