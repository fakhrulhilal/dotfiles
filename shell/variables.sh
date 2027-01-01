export DOTNET_CLI_TELEMETRY_OPTOUT=1
export ASPNETCORE_URLS="http://*:8080"
export ASPNETCORE_ENVIRONMENT="Development"

export EDITOR=vim
export OTEL_DENO=true
export WAKATIME_HOME="$HOME/.wakatime"
export DEV_DOMAIN="dev.local"
export SAN="DNS:*.blob.azurite.$DEV_DOMAIN, DNS:*.queue.azurite.$DEV_DOMAIN, DNS:*.table.azurite.$DEV_DOMAIN, DNS:*.$DEV_DOMAIN, DNS:$DEV_DOMAIN, DNS:*.lab, DNS:*.local, DNS:localhost, IP:127.0.0.1"

export CLAUDE_CODE_ENHANCED_TELEMETRY_BETA=1
export OTEL_LOG_USER_PROMPTS=1
export OTEL_LOG_TOOL_DETAILS=1
export OTEL_METRICS_EXPORTER=otlp
export OTEL_LOGS_EXPORTER=otlp
export OTEL_TRACES_EXPORTER=otlp
export OTEL_EXPORTER_OTLP_PROTOCOL=grpc
export OTEL_EXPORTER_OTLP_ENDPOINT=http://otlp.dev.local:4317
#export OTEL_RESOURCE_ATTRIBUTES=openinference.project.name=claude-code

[ "$(uname)" = Linux ] && [ -t 0 ] && export GPG_TTY="$(tty)"
