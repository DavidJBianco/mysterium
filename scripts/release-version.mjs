// Keep the full server version separate from Apple's numeric bundle fields.
export function releaseVersion(metadata, lock, previous) {
  const { version, macOSBuild: build } = metadata;
  const match = typeof version === "string" &&
    /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$/.exec(version);
  if (!match || match[4]?.split(".").some(id => /^0\d+$/.test(id))) {
    throw new Error("Invalid release version");
  }
  if (lock.version !== version || lock.packages[""].version !== version) {
    throw new Error("Package and lockfile versions differ");
  }
  if (!Number.isSafeInteger(build) || build < 1) {
    throw new Error("macOSBuild must be a positive integer");
  }
  if (previous && (version === previous.version || build <= (previous.macOSBuild ?? 1))) {
    throw new Error("Change the version and increment macOSBuild for each release");
  }
  return { version, shortVersion: match.slice(1, 4).join("."), build };
}
