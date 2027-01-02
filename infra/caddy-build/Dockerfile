# Caddy resmi ditambah satu modul, pembatas permintaan (paket B0-3). Satu-satunya image yang
# dibuat sendiri di repo ini.
#
# Yang dikunci: kedua image dasar dengan digest, semua modul Go dengan go.sum, dan biner
# hasilnya dengan sha256. Build di CI dan di server harus menghasilkan biner yang sama persis;
# kalau tidak, build gagal. sha256-nya hanya untuk linux/amd64 (CI dan server).
# Mengubah versi: runbook 02 "Memutakhirkan Caddy".
FROM caddy:2.11.9-builder@sha256:409a9e515de42fb07fda78ac23b0c37f75d6a039858c399cad3de5c1c97eeeeb AS bangun
WORKDIR /src
# CGO mati, memakai Go bawaan image, dan go.sum tidak boleh berubah.
ENV CGO_ENABLED=0 GOTOOLCHAIN=local GOFLAGS=-mod=readonly
COPY go.mod go.sum ./
RUN go mod download
COPY main.go ./
# Tag "no..." sama dengan rilis resmi Caddy: driver basis data yang tidak dipakai tidak ikut.
RUN go build -tags=nobadger,nomysql,nopgx -trimpath -buildvcs=false -ldflags='-s -w -buildid=' -o /caddy . \
    && echo '8d84f471d197db44e6f45fa4d3e12a7f74736bee216297c5af1b6dd41f8f7f95  /caddy' | sha256sum -c -

FROM caddy:2.11.9@sha256:ba5419d52b77fc3e52d78418342ed27f009d9d36dbae790d12a5dfbbde1b4ab7
COPY --from=bangun /caddy /usr/bin/caddy
