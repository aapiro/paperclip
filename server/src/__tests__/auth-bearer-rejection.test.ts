import express from "express";
import request from "supertest";
import { describe, expect, it, vi } from "vitest";
import { actorMiddleware } from "../middleware/auth.js";

function selectChain(rows: unknown[]) {
  return {
    from() {
      return {
        where() {
          return { then: (resolve: (rows: unknown[]) => void) => resolve(rows) };
        },
      };
    },
  };
}

function createDb(rowsByCall: unknown[][] = []) {
  const select = vi.fn();
  for (const rows of rowsByCall) {
    select.mockImplementationOnce(() => selectChain(rows));
  }
  // default to empty rows for any further select calls
  select.mockImplementation(() => selectChain([]));
  return { select } as any;
}

function buildApp(db: ReturnType<typeof createDb>, mode: "local_trusted" | "authenticated") {
  const app = express();
  app.use(actorMiddleware(db, { deploymentMode: mode }));
  app.get("/actor", (req, res) => {
    res.json(req.actor);
  });
  return app;
}

describe("actorMiddleware bearer rejection (local_trusted)", () => {
  it("does NOT fall back to local-board when bearer token is presented but unresolvable", async () => {
    // No board key + no agent key + no JWT match → must reject, not silently grant board.
    const db = createDb([[], []]);
    const app = buildApp(db, "local_trusted");

    const res = await request(app).get("/actor").set("Authorization", "Bearer pk_invalid_token");

    expect(res.status).toBe(200);
    expect(res.body.type).not.toBe("board");
    expect(res.body.type).toBe("none");
    expect(res.body.source).toBe("auth_rejected");
    expect(res.body.isInstanceAdmin).toBeUndefined();
  });

  it("preserves implicit local-board when NO bearer header is presented", async () => {
    const db = createDb();
    const app = buildApp(db, "local_trusted");

    const res = await request(app).get("/actor");

    expect(res.body).toMatchObject({
      type: "board",
      userId: "local-board",
      source: "local_implicit",
      isInstanceAdmin: true,
    });
  });

  it("rejects bearer when JWT fails verification (authenticated mode)", async () => {
    const db = createDb([[], []]);
    const app = buildApp(db, "authenticated");

    const res = await request(app).get("/actor").set("Authorization", "Bearer not.a.valid.jwt");

    expect(res.body.type).toBe("none");
    expect(res.body.source).toBe("auth_rejected");
  });
});
