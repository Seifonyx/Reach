// The handshakes, from the Noise Protocol Framework (noiseprotocol.org), revision 34:
//   pairing  NNpsk0  both know the code shown on the PC, and hand each other their lasting key
//   opening  IK      both prove they have the key the other one remembers
// The one difference to the paper: DH gives SHA-256 of the shared point's X, which is what Windows hands out.
using System.Text;

namespace Reach {
  sealed class Noise {
    public static readonly byte[] Prologue = Encoding.ASCII.GetBytes("Reach 1");
    byte[] ck, h, k;
    ulong n;

    public Noise(string name) {
      var b = Encoding.ASCII.GetBytes(name);
      h = new byte[32];
      b.CopyTo(h, 0);
      ck = h;
      MixHash(Prologue);
    }

    public void MixHash(byte[] d) { h = Crypt.Sha(h, d); }

    public void MixKey(byte[] d) { var r = Crypt.Hkdf(ck, d, 2); ck = r[0]; k = r[1]; n = 0; }

    public void MixKeyAndHash(byte[] d) { var r = Crypt.Hkdf(ck, d, 3); ck = r[0]; MixHash(r[1]); k = r[2]; n = 0; }

    public byte[] Seal(byte[] d) {
      byte[] c;
      using (var g = new Gcm(k)) c = Seal(g, d);
      MixHash(c);
      return c;
    }

    byte[] Seal(Gcm g, byte[] d) {
      // The handshake's data is bound to everything said so far (h), which both sides know and nobody sends.
      var r = g.Seal(n++, h, d, d.Length);
      return Bytes.Slice(r, h.Length, r.Length - h.Length);
    }

    public byte[] Open(byte[] c) {
      byte[] d;
      using (var g = new Gcm(k)) d = g.Open(n, c, 0, c.Length, h);
      if (d == null) return null;
      n++;
      MixHash(c);
      return d;
    }

    // First key: what the phone sends with. Second: what the PC sends with.
    public byte[][] Split() { return Crypt.Hkdf(ck, new byte[0], 2); }
  }

  // The PC's half of both handshakes. It answers and never starts one. null means: not for us, say nothing.
  static class Answer {
    public static byte[] Pair(byte[] psk, byte[] packet, System.Func<byte[], byte[]> accept) {
      if (packet.Length < 1 + 64 + 16) return null;
      var s = new Noise("Noise_NNpsk0_P256_AESGCM_SHA256");
      s.MixKeyAndHash(psk);
      var e = Bytes.Slice(packet, 1, 64);
      s.MixHash(e); s.MixKey(e);
      var d = s.Open(Bytes.Slice(packet, 65, packet.Length - 65));
      if (d == null) return null;
      var answer = accept(d);
      if (answer == null) return null;
      using (var mine = Key.Make()) {
        s.MixHash(mine.Public); s.MixKey(mine.Public);
        s.MixKey(mine.Agree(e));
        return Bytes.Join(new[] { Kind.PairAnswer }, mine.Public, s.Seal(answer));
      }
    }

    // known: is this phone paired? accept: gets its key and what it said, gives the answer.
    public static byte[] Open(Key me, byte[] packet, System.Func<byte[], bool> known, System.Func<byte[], byte[], byte[]> accept, out byte[][] keys) {
      keys = null;
      if (packet.Length < 1 + 64 + 80 + 16) return null;
      var s = new Noise("Noise_IK_P256_AESGCM_SHA256");
      s.MixHash(me.Public);
      var e = Bytes.Slice(packet, 1, 64);
      s.MixHash(e);
      s.MixKey(me.Agree(e));
      var phone = s.Open(Bytes.Slice(packet, 65, 80));
      if (phone == null || !known(phone)) return null;
      s.MixKey(me.Agree(phone));
      var d = s.Open(Bytes.Slice(packet, 145, packet.Length - 145));
      if (d == null) return null;
      var answer = accept(phone, d);
      if (answer == null) return null;
      using (var mine = Key.Make()) {
        s.MixHash(mine.Public);
        s.MixKey(mine.Agree(e));
        s.MixKey(mine.Agree(phone));
        var r = Bytes.Join(new[] { Kind.Welcome }, mine.Public, s.Seal(answer));
        keys = s.Split();
        return r;
      }
    }
  }
}
