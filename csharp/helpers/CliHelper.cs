#:property NoWarn=$(NoWarn);CA2266
#:package ConsoleAppFramework@5.8.1
#:package ConsoleAppFramework.CliSchema@5.8.1

#:include ./KdlHelper.cs

using System.Reflection;
using System.Text.Json;
using System.Text.Json.Serialization;
using ConsoleAppFramework;

namespace Dotfiles.Helpers;

internal sealed class CliSchemaCommands {
    /// <summary>
    ///     Print the schema of every command and option.
    /// </summary>
    /// <param name="format">
    ///     json or kdl. KDL is a usage spec (https://usage.jdx.dev/spec) to generate shell completion.
    /// </param>
    [Command("cli-schema")]
    public void PrintSchema([EnumParser<CliSchemaFormat>] CliSchemaFormat format = CliSchemaFormat.Json) {
        var app = ConsoleApp.Create();
        // registers this command in every CLI at build time; [RegisterCommands] breaks code analysis in the IDE:
        // https://github.com/Cysharp/ConsoleAppFramework/issues/190
        app.Add<CliSchemaCommands>();
        var commands = app.GetCliSchema();
        using var output = Console.OpenStandardOutput();
        if (format is CliSchemaFormat.Kdl) {
            JsonSerializer.SerializeToElement(
                UsageCliHelper.ToUsageSpec(commands), UsageJsonOpt.Default.UsageSpec).WriteKdl(output);
            return;
        }

        JsonSerializer.Serialize(output, commands, CliSchemaJsonSerializerContext.Default.CommandHelpDefinitionArray);
        output.Write("\n"u8);
    }
}

internal enum CliSchemaFormat { Json, Kdl }

internal static class CliEnum {
    // keyed by type name, the only thing the CLI schema tells about an enum
    private static readonly Dictionary<string, (string Text, Enum Value)[]> Members = new() {
        [nameof(CliSchemaFormat)] = [
            ("json", CliSchemaFormat.Json),
            ("kdl", CliSchemaFormat.Kdl)
        ]
    };

    public static void Register<TEnum>(TEnum[] values, Func<TEnum, string> getText) where TEnum : struct, Enum =>
        Members[typeof(TEnum).Name] = [.. values.Select(x => (getText(x), (Enum)x))];

    public static (string Text, Enum Value)[]? Find(string typeName) =>
        Members.GetValueOrDefault(typeName.TrimEnd('?', '[', ']'));
}

[AttributeUsage(AttributeTargets.Parameter)]
internal sealed class EnumParserAttribute<TEnum> : Attribute, IArgumentParser<TEnum> where TEnum : struct, Enum {
    public static bool TryParse(ReadOnlySpan<char> s, out TEnum result) {
        var members = CliEnum.Find(typeof(TEnum).Name) ?? throw new InvalidOperationException(
            $"Call CliEnum.Register for {typeof(TEnum).Name} before running the app");
        var text = Normalize(s.ToString());
        var match = Array.Find(members, x => Normalize(x.Text).Equals(text, StringComparison.OrdinalIgnoreCase));
        result = match.Value is TEnum value ? value : default;
        return match.Value is not null;
    }

    private static string Normalize(string text) => text.Replace("-", "").Replace("_", "");
}

// https://usage.jdx.dev/spec
internal sealed record UsageSpec(string Name, string Bin, string? Version, string? About, UsageCommand[] Cmd);

internal sealed record UsageCommand(
    [property: JsonPropertyName(KdlHelper.Argument)] string Name,
    string? Help,
    string[] Alias,
    UsageOption[] Arg,
    UsageOption[] Flag,
    UsageCommand[] Cmd);

internal sealed record UsageOption(
    [property: JsonPropertyName(KdlHelper.Argument)] string Usage,
    string? Help,
    bool Required,
    bool Var,
    string[] Choices);

[JsonSerializable(typeof(UsageSpec))]
[JsonSourceGenerationOptions(
    PropertyNamingPolicy = JsonKnownNamingPolicy.SnakeCaseLower,
    DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingDefault)]
internal sealed partial class UsageJsonOpt : JsonSerializerContext;

internal static class UsageCliHelper {
    public static UsageSpec ToUsageSpec(CommandHelpDefinition[] commands) {
        var app = Assembly.GetEntryAssembly()!;
        var name = app.GetName().Name!;
        return new UsageSpec(
            name, name, app.GetName().Version?.ToString(3),
            app.GetCustomAttribute<AssemblyDescriptionAttribute>()?.Description, ToCommands(commands));
    }

    private static UsageCommand[] ToCommands(IEnumerable<CommandHelpDefinition> commands, int depth = 0) => [
        .. commands.GroupBy(x => GetPath(x)[depth]).Select(group => {
            var command = group.FirstOrDefault(x => GetPath(x).Length == depth + 1);
            var options = command?.Options.Where(x => !x.IsHidden).ToLookup(x => x.Index is not null);
            return new UsageCommand(
                group.Key, command?.Description, command?.CommandName.Split('|')[1..] ?? [],
                [.. options?[true].Select(ToOption) ?? []], [.. options?[false].Select(ToOption) ?? []],
                ToCommands(group.Where(x => x != command), depth + 1));
        })
    ];

    private static string[] GetPath(CommandHelpDefinition command) => command.CommandName.Split('|')[0].Split(' ');

    private static UsageOption ToOption(CommandOptionHelpDefinition option) {
        var names = string.Join(' ', option.Options);
        var usage = option switch {
            { Index: { } index } => $"<arg{index}>",
            { IsFlag: true } => names,
            _ => $"{names} <{option.Options[^1].TrimStart('-')}>"
        };
        return new UsageOption(
            usage, option.Description, option is { IsRequired: true, IsFlag: false },
            option.IsParams || option.ValueTypeName.Contains("[]"),
            [.. CliEnum.Find(option.ValueTypeName)?.Select(x => x.Text) ?? []]);
    }
}
