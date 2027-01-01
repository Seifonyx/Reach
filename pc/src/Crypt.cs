// The cryptography, all of it Windows' own: P-256 keys, SHA-256, AES-256-GCM.
using System;
using System.Runtime.InteropServices;
using System.Security.Cryptography;

namespace Reach {
  static class Crypt {
    public const int PubLen = 64;
    static readonly RandomNumberGenerator rng = RandomNumberGenerator.Create();

    public static byte[] Random(int n) { var b = new byte[n]; rng.GetBytes(b); return b; }

    public static byte[] Sha(params byte[][] parts) {
      using (var h = new SHA256CryptoServiceProvider()) return h.ComputeHash(Bytes.Join(parts));
    }

    public static byte[] Hmac(byte[] key, params byte[][] parts) {
      using (var h = new HMACSHA256(key)) return h.ComputeHash(Bytes.Join(parts));
    }

    // Noise's HKDF: two or three keys from one secret.
    public static byte[][] Hkdf(byte[] ck, byte[] input, int n) {
      byte[] t = Hmac(ck, input);
      var r = new byte[n][];
      byte[] last = new byte[0];
      for (int i = 0; i < n; i++) r[i] = last = Hmac(t, last, new[] { (byte)(i + 1) });
      return r;
    }

    public static bool Same(byte[] a, byte[] b) {
      if (a == null || b == null || a.Length != b.Length) return false;
      int d = 0;
      for (int i = 0; i < a.Length; i++) d |= a[i] ^ b[i];
      return d == 0;
    }
  }

  // A P-256 key pair. Public keys travel as X and Y, 64 bytes.
  sealed class Key : IDisposable {
    readonly CngKey key;
    readonly byte[] raw;       // Windows doesn't export a key again that came from outside, so it is kept
    public readonly byte[] Public;

    Key(CngKey k, byte[] raw) {
      key = k;
      Public = Bytes.Slice(k.Export(CngKeyBlobFormat.EccPublicBlob), 8, 64);
      this.raw = raw ?? Bytes.Slice(k.Export(CngKeyBlobFormat.EccPrivateBlob), 8, 96);
    }

    public static Key Make() {
      var p = new CngKeyCreationParameters();
      p.ExportPolicy = CngExportPolicies.AllowPlaintextExport;
      return new Key(CngKey.Create(CngAlgorithm.ECDiffieHellmanP256, null, p), null);
    }

    // X, Y and the secret number, 96 bytes.
    public static Key Load(byte[] raw) {
      return new Key(CngKey.Import(Bytes.Join(new byte[] { 0x45, 0x43, 0x4B, 0x32, 32, 0, 0, 0 }, raw), CngKeyBlobFormat.EccPrivateBlob), raw);
    }

    public byte[] Save() { return (byte[])raw.Clone(); }

    // SHA-256 of the shared point's X. Throws when the other key isn't on the curve.
    public byte[] Agree(byte[] pub) {
      if (pub.Length != 64) throw new CryptographicException("key length");
      var blob = Bytes.Join(new byte[] { 0x45, 0x43, 0x4B, 0x31, 32, 0, 0, 0 }, pub);
      using (var other = CngKey.Import(blob, CngKeyBlobFormat.EccPublicBlob))
      using (var dh = new ECDiffieHellmanCng(key)) {
        dh.KeyDerivationFunction = ECDiffieHellmanKeyDerivationFunction.Hash;
        dh.HashAlgorithm = CngAlgorithm.Sha256;
        return dh.DeriveKeyMaterial(other);
      }
    }

    public void Dispose() { key.Dispose(); }
  }

  // AES-256-GCM. .NET Framework has no class for it, Windows does.
  sealed class Gcm : IDisposable {
    [DllImport("bcrypt.dll", CharSet = CharSet.Unicode)] static extern int BCryptOpenAlgorithmProvider(out IntPtr h, string id, string impl, int f);
    [DllImport("bcrypt.dll", CharSet = CharSet.Unicode)] static extern int BCryptSetProperty(IntPtr h, string p, string v, int n, int f);
    [DllImport("bcrypt.dll")] static extern int BCryptGenerateSymmetricKey(IntPtr alg, out IntPtr key, IntPtr obj, int objLen, byte[] secret, int n, int f);
    [DllImport("bcrypt.dll")] static extern int BCryptDestroyKey(IntPtr key);
    [DllImport("bcrypt.dll")] static extern int BCryptEncrypt(IntPtr key, IntPtr i, int n, ref Info info, IntPtr iv, int ivLen, IntPtr o, int oLen, out int done, int f);
    [DllImport("bcrypt.dll")] static extern int BCryptDecrypt(IntPtr key, IntPtr i, int n, ref Info info, IntPtr iv, int ivLen, IntPtr o, int oLen, out int done, int f);

    [StructLayout(LayoutKind.Sequential)] struct Info {
      public int Size, Version;
      public IntPtr Nonce; public int NonceLen;
      public IntPtr Aad; public int AadLen;
      public IntPtr Tag; public int TagLen;
      public IntPtr Mac; public int MacLen;
      public int AadTotal; public long DataTotal; public int Flags;
    }

    static readonly IntPtr alg = Open();
    IntPtr key;

    static IntPtr Open() {
      IntPtr h;
      if (BCryptOpenAlgorithmProvider(out h, "AES", null, 0) != 0) throw new CryptographicException("AES");
      const string mode = "ChainingModeGCM";
      if (BCryptSetProperty(h, "ChainingMode", mode, (mode.Length + 1) * 2, 0) != 0) throw new CryptographicException("GCM");
      return h;
    }

    public Gcm(byte[] secret) {
      if (secret.Length != 32 || BCryptGenerateSymmetricKey(alg, out key, IntPtr.Zero, 0, secret, 32, 0) != 0) throw new CryptographicException("key");
    }

    // 12 bytes: four zeros and the number, which is never used twice with a key.
    static unsafe void Number(byte* p, ulong n) {
      for (int i = 0; i < 4; i++) p[i] = 0;
      for (int i = 0; i < 8; i++) p[4 + i] = (byte)(n >> (56 - 8 * i));
    }

    unsafe int Run(bool seal, ulong n, byte* aad, int aadLen, byte* i, int len, byte* o, byte* tag) {
      byte* nonce = stackalloc byte[12];
      Number(nonce, n);
      var f = new Info();
      f.Size = Marshal.SizeOf(typeof(Info)); f.Version = 1;
      f.Nonce = (IntPtr)nonce; f.NonceLen = 12;
      f.Aad = (IntPtr)aad; f.AadLen = aadLen;
      f.Tag = (IntPtr)tag; f.TagLen = 16;
      int done;
      lock (this) {
        if (key == IntPtr.Zero) return -1;
        return seal ? BCryptEncrypt(key, (IntPtr)i, len, ref f, IntPtr.Zero, 0, (IntPtr)o, len, out done, 0)
                    : BCryptDecrypt(key, (IntPtr)i, len, ref f, IntPtr.Zero, 0, (IntPtr)o, len, out done, 0);
      }
    }

    // head stays readable but can't be changed; the answer is head, sealed data and 16 bytes of proof.
    public unsafe byte[] Seal(ulong n, byte[] head, byte[] data, int len) {
      var r = new byte[head.Length + len + 16];
      Buffer.BlockCopy(head, 0, r, 0, head.Length);
      byte none = 0;
      fixed (byte* p = r, d = data) {
        if (Run(true, n, head.Length == 0 ? &none : p, head.Length, d == null ? &none : d, len, p + head.Length, p + head.Length + len) != 0)
          throw new CryptographicException("seal");
      }
      return r;
    }

    // null when anything was changed.
    public unsafe byte[] Open(ulong n, byte[] packet, int headLen, int total, byte[] aad) {
      int len = total - headLen - 16;
      if (len < 0) return null;
      var r = new byte[len];
      byte none = 0;
      fixed (byte* p = packet, o = r, a = aad) {
        int hr = Run(false, n, aad != null ? (a == null ? &none : a) : p, aad != null ? aad.Length : headLen,
                     p + headLen, len, o == null ? &none : o, p + headLen + len);
        return hr == 0 ? r : null;
      }
    }

    public void Dispose() { lock (this) { if (key != IntPtr.Zero) BCryptDestroyKey(key); key = IntPtr.Zero; } }
  }
}
