# Everything to make, test and look at games: no graphics card, no screen, and nothing of your own computer but the folder
# that you give it. How to use it: docs/container.md.
FROM ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09

# Xvfb is the screen, Mesa imitates the graphics card. The rest is what Godot loads when it opens a window.
RUN apt-get update -qq \
 && apt-get install -y -qq --no-install-recommends ca-certificates git python3 xvfb xauth mesa-vulkan-drivers libgl1 libegl1 \
    libfontconfig1 libx11-6 libxcursor1 libxext6 libxi6 libxinerama1 libxkbcommon0 libxrandr2 libxrender1 \
 && rm -rf /var/lib/apt/lists/*

ENV BOULDERCAT_HOME=/opt/bouldercat-home BOULDERCAT_COMMAND=bouldercat PYTHONDONTWRITEBYTECODE=1

# Godot, checked by its checksum, before the tools: it stays when only a script changes. A whole number of seconds as its
# date, because images keep no more than that, and "api" remembers its answers by it.
WORKDIR /opt/bouldercat
COPY bouldercat ./
COPY tools tools
COPY engine engine
RUN ./bouldercat setup \
 && touch -d 2026-01-01 "$BOULDERCAT_HOME"/godot/* \
 && ./bouldercat api Node > /dev/null \
 && chmod -R a+rX "$BOULDERCAT_HOME" && chmod a+x "$BOULDERCAT_HOME"/godot/* \
 && mkdir -m 1777 "$BOULDERCAT_HOME"/templates # For what "export" downloads.
COPY . .
RUN ln -s /opt/bouldercat/bouldercat /usr/local/bin/bouldercat \
 && mkdir /work && chown ubuntu /work

# Any other --user works too, so what is written gets the right owner. HOME is then a folder that everyone may write in.
USER ubuntu
ENV HOME=/tmp
WORKDIR /work
ENTRYPOINT ["bouldercat"]
CMD ["--help"]
