import { IssuanceError, reissueCredentials } from "./issuance.ts";

function assert(value: unknown, message = "Assertion failed"): asserts value {
  if (!value) throw new Error(message);
}
const fence = "00000000-0000-4000-8000-000000000001";
for (
  const failure of [null, "begin", "replace", "register", "malformed"] as const
) {
  Deno.test(`reissue ordering and fail-closed behavior: ${failure ?? "success"}`, async () => {
    const calls: string[] = [];
    const run = (stage: string) => {
      calls.push(stage);
      if (failure === stage) throw new Error("Private upstream detail");
    };
    let error: unknown;
    try {
      const result = await reissueCredentials({
        begin: () => {
          run("begin");
          return Promise.resolve(failure === "malformed" ? "bad" : fence);
        },
        replace: () => {
          run("replace");
          return Promise.resolve();
        },
        register: (value) => {
          assert(value === fence);
          run("register");
          return Promise.resolve("2026-12-13T00:00:00Z");
        },
      });
      assert(result === "2026-12-13T00:00:00Z");
    } catch (e) {
      error = e;
    }
    if (failure) {
      assert(error instanceof IssuanceError);
      assert(!String(error).includes("Private upstream detail"));
    } else assert(!error);
    const expected = failure === "begin" || failure === "malformed"
      ? ["begin"]
      : failure === "replace"
      ? ["begin", "replace"]
      : ["begin", "replace", "register"];
    assert(JSON.stringify(calls) === JSON.stringify(expected));
  });
}

Deno.test("uncertain native response never registers or releases the fence", async () => {
  let registered = false;
  try {
    await reissueCredentials({
      begin: () => Promise.resolve(fence),
      replace: () =>
        Promise.reject(new TypeError("Network interrupted after commit")),
      register: () => {
        registered = true;
        return Promise.resolve("");
      },
    });
    throw new Error("Expected failure");
  } catch (error) {
    assert(error instanceof IssuanceError && error.stage === "replace");
  }
  assert(!registered);
});
