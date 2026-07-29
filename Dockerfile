FROM alpine:3.21

RUN apk add --no-cache curl jq python3 \
    && addgroup -g 10001 lab \
    && adduser -D -H -u 10001 -G lab lab

WORKDIR /app
COPY --chown=lab:lab src/ src/
COPY --chown=lab:lab bin/ bin/
COPY --chown=lab:lab public/ public/

ENV JQ=jq
ENV MODEL_FILE=/app/src/model.jq
ENV PORT=8080
EXPOSE 8080
USER lab

HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
  CMD curl --fail --silent http://127.0.0.1:8080/health >/dev/null || exit 1

ENTRYPOINT ["python3", "/app/bin/server.py"]
