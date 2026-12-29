using System.Buffers;
using System.Runtime.InteropServices;
using System.Text.Json;

namespace Dotfiles.Helpers;

/// <summary>
/// An implementation of KDL format.
/// See https://kdl.dev.
/// </summary>
public static class KdlHelper {
    public const string Argument = "@";

    private static readonly SearchValues<byte> Escaped = SearchValues.Create("\"\\\n\r\t"u8);

    extension(JsonElement spec) {
        public void WriteKdl(Stream stream) {
            var output = new ArrayBufferWriter<byte>();
            foreach (var member in spec.EnumerateObject()) WriteNodes(output, member, 0);
            stream.Write(output.WrittenSpan);
        }
    }

    // Arrays become child nodes, "@" the argument of its node, and other values its properties.
    private static void WriteNodes(IBufferWriter<byte> output, JsonProperty node, int depth) {
        if (node.Value.ValueKind is JsonValueKind.Array && node.Value.GetArrayLength() == 0) return;
        if (node.Value.ValueKind is JsonValueKind.Array && node.Value[0].ValueKind is JsonValueKind.Object) {
            foreach (var item in node.Value.EnumerateArray()) WriteNode(output, node, item, depth);
            return;
        }

        WriteName(output, node, depth);
        if (node.Value.ValueKind is JsonValueKind.Array)
            foreach (var item in node.Value.EnumerateArray()) WriteValue(output, item);
        else WriteValue(output, node.Value);
        output.Write("\n"u8);
    }

    private static void WriteNode(IBufferWriter<byte> output, JsonProperty node, JsonElement item, int depth) {
        WriteName(output, node, depth);
        foreach (var member in item.EnumerateObject().Where(x => x.Value.ValueKind is not JsonValueKind.Array))
            WriteValue(output, member.Value, member.NameEquals(Argument) ? default : GetName(member));

        if (item.EnumerateObject().Any(x => x.Value.ValueKind is JsonValueKind.Array && x.Value.GetArrayLength() > 0)) {
            output.Write(" {\n"u8);
            foreach (var member in item.EnumerateObject().Where(x => x.Value.ValueKind is JsonValueKind.Array))
                WriteNodes(output, member, depth + 1);
            WriteIndent(output, depth);
            output.Write("}"u8);
        }

        output.Write("\n"u8);
    }

    private static ReadOnlySpan<byte> GetName(JsonProperty member) => JsonMarshal.GetRawUtf8PropertyName(member);

    private static void WriteName(IBufferWriter<byte> output, JsonProperty node, int depth) {
        WriteIndent(output, depth);
        output.Write(GetName(node));
    }

    private static void WriteIndent(IBufferWriter<byte> output, int depth) {
        for (var i = 0; i < depth; i++) output.Write("    "u8);
    }

    private static void WriteValue(IBufferWriter<byte> output, JsonElement value, ReadOnlySpan<byte> name = default) {
        output.Write(" "u8);
        if (!name.IsEmpty) {
            output.Write(name);
            output.Write("="u8);
        }

        var raw = JsonMarshal.GetRawUtf8Value(value);
        if (value.ValueKind is JsonValueKind.String) {
            WriteText(output, raw);
            return;
        }

        if (value.ValueKind is not JsonValueKind.Number) output.Write("#"u8);
        output.Write(raw);
    }

    // JSON escapes such as \u0027 are not valid in KDL, so unescape the text first.
    private static void WriteText(IBufferWriter<byte> output, ReadOnlySpan<byte> json) {
        var reader = new Utf8JsonReader(json);
        reader.Read();
        var buffer = new byte[json.Length];
        ReadOnlySpan<byte> text = buffer.AsSpan(0, reader.CopyString(buffer));
        output.Write("\""u8);
        for (int i; (i = text.IndexOfAny(Escaped)) >= 0; text = text[(i + 1)..]) {
            output.Write(text[..i]);
            output.Write(text[i] switch {
                (byte)'"' => "\\\""u8,
                (byte)'\\' => "\\\\"u8,
                (byte)'\n' => "\\n"u8,
                (byte)'\r' => "\\r"u8,
                _ => "\\t"u8
            });
        }

        output.Write(text);
        output.Write("\""u8);
    }
}
