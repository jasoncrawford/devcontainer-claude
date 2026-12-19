FROM node:26-bookworm

ARG TZ
ENV TZ="$TZ"

ARG CLAUDE_CODE_CHANNEL=latest

# Install basic development tools and iptables/ipset.
#
# The libnss3..libasound2 group is the system-library set required by
# headless Chromium (used by Playwright/Puppeteer for browser automation,
# visual regression testing, etc.). Playwright's `playwright install
# chromium` only downloads the browser binary; it cannot install these
# system .so files because the node user has no apt access at runtime,
# and the firewall blocks deb.debian.org anyway. Baking them into the
# image lets `playwright install chromium` produce a working browser.
# hadolint ignore=DL3008
RUN apt-get update && apt-get install -y --no-install-recommends \
  less \
  git \
  procps \
  sudo \
  fzf \
  zsh \
  man-db \
  unzip \
  gnupg2 \
  gh \
  iptables \
  ipset \
  iproute2 \
  dnsutils \
  aggregate \
  jq \
  nano \
  vim \
  libnss3 \
  libnspr4 \
  libdbus-1-3 \
  libatk1.0-0 \
  libatk-bridge2.0-0 \
  libatspi2.0-0 \
  libcups2 \
  libxkbcommon0 \
  libxcomposite1 \
  libxdamage1 \
  libxfixes3 \
  libxrandr2 \
  libgbm1 \
  libcairo2 \
  libpango-1.0-0 \
  libasound2 \
  && apt-get clean && rm -rf /var/lib/apt/lists/*

# Ensure default node user has access to /usr/local/share
RUN mkdir -p /usr/local/share/npm-global && \
  chown -R node:node /usr/local/share

# hadolint ignore=DL3064
ARG USERNAME=node

# Persist bash history.
RUN mkdir /commandhistory \
  && touch /commandhistory/.bash_history \
  && chown -R "$USERNAME" /commandhistory

# Set `DEVCONTAINER` environment variable to help with orientation
ENV DEVCONTAINER=true

# Create workspace and config directories and set permissions
RUN mkdir -p /workspace/node_modules /home/node/.claude/plugins && \
  chown -R node:node /workspace /home/node/.claude

WORKDIR /workspace

ARG GIT_DELTA_VERSION=0.18.2
# hadolint ignore=DL3047
RUN ARCH=$(dpkg --print-architecture) && \
  wget "https://github.com/dandavison/delta/releases/download/${GIT_DELTA_VERSION}/git-delta_${GIT_DELTA_VERSION}_${ARCH}.deb" && \
  dpkg -i "git-delta_${GIT_DELTA_VERSION}_${ARCH}.deb" && \
  rm "git-delta_${GIT_DELTA_VERSION}_${ARCH}.deb"

# Set up non-root user
USER node

# Install global packages
ENV NPM_CONFIG_PREFIX=/usr/local/share/npm-global
ENV PATH=/home/node/.local/bin:$PATH:/usr/local/share/npm-global/bin

# Set the default shell to zsh rather than sh
ENV SHELL=/bin/zsh

# Set the default editor and visual
ENV EDITOR=nano
ENV VISUAL=nano

# Default powerline10k theme
ARG ZSH_IN_DOCKER_VERSION=1.2.0
# hadolint ignore=DL3047,DL4001
RUN sh -c "$(wget -O- https://github.com/deluan/zsh-in-docker/releases/download/v${ZSH_IN_DOCKER_VERSION}/zsh-in-docker.sh)" -- \
  -p git \
  -p fzf \
  -a "source /usr/share/doc/fzf/examples/key-bindings.zsh" \
  -a "source /usr/share/doc/fzf/examples/completion.zsh" \
  -a "export PROMPT_COMMAND='history -a' && export HISTFILE=/commandhistory/.bash_history" \
  -x

# Install Claude Code (native installer, auto-updates at runtime)
# hadolint ignore=DL4006,DL4001
RUN curl -fsSL https://claude.ai/install.sh | bash -s ${CLAUDE_CODE_CHANNEL}

# Install brunel (Claude Code agent shell) from the npm registry.
# This is a fallback: post-create.sh installs brunel-agent@latest on every new container,
# so containers get the current release even when this image is stale.
# Don't install via the `github:jasoncrawford/brunel` shorthand: npm's git-dep path
# (clone+pack+nested install) races on packages with many optional native-binary deps
# and fails with TAR_ENTRY_ERROR. Registry installs use the plain tarball path and are
# unaffected.
# hadolint ignore=DL3016
RUN npm install -g brunel-agent

# Copy and set up scripts
COPY init-firewall.sh post-create.sh post-start.sh claude-sdk-fix-libc.sh /usr/local/bin/
USER root
RUN chmod +x /usr/local/bin/init-firewall.sh /usr/local/bin/post-create.sh /usr/local/bin/post-start.sh /usr/local/bin/claude-sdk-fix-libc.sh && \
  echo "node ALL=(root) NOPASSWD: /usr/local/bin/init-firewall.sh" > /etc/sudoers.d/node-firewall && \
  chmod 0440 /etc/sudoers.d/node-firewall && \
  chown -R node:node /home/node/.claude
# hadolint ignore=DL3066
USER node
