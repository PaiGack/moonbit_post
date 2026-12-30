# .ide/Dockerfile
FROM cnbcool/default-dev-env:latest

RUN apt-get update && apt-get install -y \
      gcc libc6-dev libssl-dev strace python3 openssl \
      nginx nginx-full nginx-extras rclone \
    && rm -rf /var/lib/apt/lists/*

# The MoonBit toolchain.
RUN curl -fsSL https://cli.moonbitlang.cn/install/unix.sh | bash \
     && "/root/.moon/bin/moon" version

COPY scripts/mooncakes-ustc.json /root/.moon/config.json

# The ClaudeCode + agy + codex && cc-switch
RUN curl -fsSL https://downloads.claude.ai/claude-code-releases/bootstrap.sh | bash \
     && curl -fsSL https://antigravity.google/cli/install.sh | bash \
     && curl -fsSL https://chatgpt.com/codex/install.sh | sh \
     && curl -fsSL https://github.com/SaladDay/cc-switch-cli/releases/latest/download/install.sh | bash


ENV PATH="$PATH:/root/.local/bin:/root/.moon/bin"

ENV workspace="/workspace"

RUN code-server --install-extension tamasfe.even-better-toml \
     && code-server --install-extension usernamehw.errorlens \
     && code-server --install-extension chanhx.crabviz \
     && code-server --install-extension moonbit.moonbit-lang \
     && code-server --install-extension Anthropic.claude-code \
     && code-server --install-extension openai.chatgpt
