FROM debian:bookworm-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends usbip \
    && rm -rf /var/lib/apt/lists/*

EXPOSE 3240
CMD ["usbipd"]
