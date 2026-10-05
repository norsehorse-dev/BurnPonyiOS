const BP_INFO = "BurnPony-v1-key";
const BP_PBKDF2_ITERATIONS = 600000;

function bpB64Decode(s) {
  const bin = atob(s);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

function bpB64Encode(bytes) {
  let bin = "";
  for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
  return btoa(bin);
}

function bpFragmentDecode(fragment) {
  let s = fragment.replace(/-/g, "+").replace(/_/g, "/");
  while (s.length % 4 !== 0) s += "=";
  const key = bpB64Decode(s);
  if (key.length !== 32) throw new Error("bad key length");
  return key;
}

function bpFragmentEncode(keyBytes) {
  return bpB64Encode(keyBytes).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function bpCanonicalPassword(password) {
  return password.normalize("NFC").replace(/^[\s\uFEFF]+|[\s\uFEFF]+$/g, "");
}

async function bpDeriveKey(fragmentKey, salt, password) {
  let ikm = fragmentKey;
  if (password !== null && password !== undefined) {
    const pwKey = await crypto.subtle.importKey(
      "raw", new TextEncoder().encode(bpCanonicalPassword(password)), "PBKDF2", false, ["deriveBits"]);
    const stretched = new Uint8Array(await crypto.subtle.deriveBits(
      { name: "PBKDF2", hash: "SHA-256", salt: salt, iterations: BP_PBKDF2_ITERATIONS },
      pwKey, 256));
    const combined = new Uint8Array(64);
    combined.set(fragmentKey, 0);
    combined.set(stretched, 32);
    ikm = combined;
  }
  const hkdfKey = await crypto.subtle.importKey("raw", ikm, "HKDF", false, ["deriveKey"]);
  return crypto.subtle.deriveKey(
    { name: "HKDF", hash: "SHA-256", salt: salt, info: new TextEncoder().encode(BP_INFO) },
    hkdfKey, { name: "AES-GCM", length: 256 }, false, ["encrypt", "decrypt"]);
}

// noSelect ("Discourage copying") rides INSIDE the encrypted payload, exactly
// like autoHideSeconds, so the relay never learns which notes carry it. The key
// is emitted only when the flag is on, so a note without it is byte-identical
// to every note created before the field existed.
async function bpEncrypt(text, autoHideSeconds, fragmentKey, salt, nonce, password, noSelect) {
  const payloadObj = { v: 1, t: text, ah: autoHideSeconds };
  if (noSelect === true) payloadObj.ns = true;
  const payload = JSON.stringify(payloadObj);
  const key = await bpDeriveKey(fragmentKey, salt, password);
  const ct = new Uint8Array(await crypto.subtle.encrypt(
    { name: "AES-GCM", iv: nonce }, key, new TextEncoder().encode(payload)));
  return {
    v: 1,
    pw: password !== null && password !== undefined,
    salt: bpB64Encode(salt),
    nonce: bpB64Encode(nonce),
    ct: bpB64Encode(ct)
  };
}

async function bpDecrypt(envelope, fragmentKey, password) {
  if (envelope.v !== 1) throw new Error("unsupported envelope version");
  const salt = bpB64Decode(envelope.salt);
  const nonce = bpB64Decode(envelope.nonce);
  const ct = bpB64Decode(envelope.ct);
  const key = await bpDeriveKey(fragmentKey, salt, envelope.pw ? password : null);
  const pt = new Uint8Array(await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: nonce }, key, ct));
  const payload = JSON.parse(new TextDecoder().decode(pt));
  if (payload.v !== 1) throw new Error("unsupported payload version");
  // ns is absent on every note created before the flag existed. Callers must
  // treat it as a strict boolean: `payload.ns === true`, never truthiness.
  return payload;
}

// ===========================================================================
// Envelope v2: multi-reader threshold unlock and double-bottom (decoy) notes.
// Frozen cross-implementation format, proven byte-for-byte against Python,
// Swift, and Kotlin by burnpony_v2_vectors.json. Pure WebCrypto, no WASM.
// ===========================================================================
const BP2_DECOY_SLOTS = 3;

// base64url decode without the 32-byte fragment-key length check.
function bp2B64urlDecode(s) {
  let t = s.replace(/-/g, "+").replace(/_/g, "/");
  while (t.length % 4 !== 0) t += "=";
  return bpB64Decode(t);
}

function bp2Concat() {
  let n = 0;
  for (const a of arguments) n += a.length;
  const out = new Uint8Array(n);
  let k = 0;
  for (const a of arguments) { out.set(a, k); k += a.length; }
  return out;
}

async function bp2Pbkdf2(pwBytes, salt) {
  const k = await crypto.subtle.importKey("raw", pwBytes, "PBKDF2", false, ["deriveBits"]);
  return new Uint8Array(await crypto.subtle.deriveBits(
    { name: "PBKDF2", hash: "SHA-256", salt: salt, iterations: BP_PBKDF2_ITERATIONS }, k, 256));
}

async function bp2Hkdf(ikm, salt, info) {
  const k = await crypto.subtle.importKey("raw", ikm, "HKDF", false, ["deriveBits"]);
  return new Uint8Array(await crypto.subtle.deriveBits(
    { name: "HKDF", hash: "SHA-256", salt: salt, info: info }, k, 256));
}

async function bp2AesDecrypt(keyBytes, nonce, ctTag) {
  const k = await crypto.subtle.importKey("raw", keyBytes, "AES-GCM", false, ["decrypt"]);
  return new Uint8Array(await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: nonce, tagLength: 128 }, k, ctTag));
}

// Shamir Secret Sharing over GF(2^8), reduction poly 0x11b, generator 3.
const BP2_GF_EXP = new Uint8Array(512), BP2_GF_LOG = new Uint8Array(256);
(function () {
  const xtime = (a) => { a <<= 1; if (a & 0x100) a ^= 0x11b; return a & 0xff; };
  let x = 1;
  for (let i = 0; i < 255; i++) { BP2_GF_EXP[i] = x; BP2_GF_LOG[x] = i; x ^= xtime(x); }
  for (let i = 255; i < 512; i++) BP2_GF_EXP[i] = BP2_GF_EXP[i - 255];
})();
const bp2GfMul = (a, b) => (a === 0 || b === 0) ? 0 : BP2_GF_EXP[BP2_GF_LOG[a] + BP2_GF_LOG[b]];
const bp2GfInv = (a) => BP2_GF_EXP[255 - BP2_GF_LOG[a]];

function bp2SssCombine(shares) { // shares: [[x, Uint8Array]]
  const len = shares[0][1].length, out = new Uint8Array(len);
  for (let j = 0; j < len; j++) {
    let acc = 0;
    for (let i = 0; i < shares.length; i++) {
      const xi = shares[i][0], yi = shares[i][1];
      let num = 1, den = 1;
      for (let m = 0; m < shares.length; m++) {
        if (m === i) continue;
        const xm = shares[m][0];
        num = bp2GfMul(num, xm); den = bp2GfMul(den, xi ^ xm);
      }
      acc ^= bp2GfMul(yi[j], bp2GfMul(num, bp2GfInv(den)));
    }
    out[j] = acc;
  }
  return out;
}

// Parse a share fragment record: magic(0x02) t n x flags [salt(16) nonce(12) gcm(share) | share]
async function bp2UnwrapShare(fragment, password) {
  const blob = bp2B64urlDecode(fragment);
  if (blob.length < 5 || blob[0] !== 0x02) throw new Error("not a v2 share");
  const t = blob[1], n = blob[2], x = blob[3], flags = blob[4], body = blob.slice(5);
  if (flags & 0x01) {
    const salt = body.slice(0, 16), wn = body.slice(16, 28), wrapped = body.slice(28);
    const wkey = await bp2Hkdf(await bp2Pbkdf2(new TextEncoder().encode(bpCanonicalPassword(password || "")), salt),
      salt, new TextEncoder().encode("BurnPony-v2-share"));
    return { t: t, n: n, x: x, share: await bp2AesDecrypt(wkey, wn, wrapped) };
  }
  return { t: t, n: n, x: x, share: body };
}

// A single-payload v2 note (plain no-password, or a reconstructed threshold master).
async function bp2SingleDecrypt(envelope, masterOrKey) {
  const salt = bpB64Decode(envelope.salt), nonce = bpB64Decode(envelope.nonce), ct = bpB64Decode(envelope.ct);
  const key = await bp2Hkdf(masterOrKey, salt, new TextEncoder().encode("BurnPony-v2-key"));
  const payload = JSON.parse(new TextDecoder().decode(await bp2AesDecrypt(key, nonce, ct)));
  if (payload.v !== 2) throw new Error("unsupported payload version");
  return payload;
}

async function bp2SlotKey(fragmentKey, salt, password, index) {
  const ikm = bp2Concat(fragmentKey, await bp2Pbkdf2(new TextEncoder().encode(bpCanonicalPassword(password)), salt));
  return bp2Hkdf(ikm, salt, bp2Concat(new TextEncoder().encode("BurnPony-v2-slot"), new Uint8Array([index])));
}

// Double-bottom note: try each slot; return the first that authenticates. A
// wrong password fails every slot identically, so nothing reveals whether a
// second (or third) compartment exists.
async function bp2DecoyDecrypt(envelope, fragmentKey, password) {
  const ct = bpB64Decode(envelope.ct), salt = bpB64Decode(envelope.salt);
  const slotLen = ct.length / BP2_DECOY_SLOTS;
  for (let i = 0; i < BP2_DECOY_SLOTS; i++) {
    const slot = ct.slice(i * slotLen, (i + 1) * slotLen);
    try {
      const block = await bp2AesDecrypt(await bp2SlotKey(fragmentKey, salt, password, i), slot.slice(0, 12), slot.slice(12));
      const dv = new DataView(block.buffer, block.byteOffset, block.byteLength);
      const len = dv.getUint32(0, false);
      const payload = JSON.parse(new TextDecoder().decode(block.slice(4, 4 + len)));
      if (payload.v !== 2) throw new Error("unsupported payload version");
      return payload;
    } catch (e) { /* try the next slot */ }
  }
  throw new Error("wrong password");
}

// Version-aware dispatch used by the reveal flow.
async function bpDecryptEnvelope(envelope, fragment, password) {
  if (envelope.v === 1) return bpDecrypt(envelope, fragment.key, password);
  if (envelope.v === 2) {
    if (envelope.pw) return bp2DecoyDecrypt(envelope, fragment.key, password);
    return bp2SingleDecrypt(envelope, fragment.key);
  }
  throw new Error("unsupported envelope version");
}
