#!/bin/bash

PCRE=pcre2-10.49
ZLIB=zlib-1.3.2
OPENSSL=openssl-3.5.9
JOBS=12

if [ ! -f ../$OPENSSL.tar.gz ]; then wget -O ../$OPENSSL.tar.gz https://github.com/openssl/openssl/releases/download/$OPENSSL/$OPENSSL.tar.gz; fi
if [ ! -f ../$ZLIB.tar.gz ]; then wget -O ../$ZLIB.tar.gz https://zlib.net/fossils/$ZLIB.tar.gz; fi
if [ ! -f ../$PCRE.tar.gz ]; then wget -O ../$PCRE.tar.gz https://github.com/PCRE2Project/pcre2/releases/download/$PCRE/$PCRE.tar.gz; fi

rm -rf objs || exit 1
mkdir -p objs/lib || exit 1
cd objs/lib || exit 1
echo "==> Extracting archives..."
tar -xf ../../../$OPENSSL.tar.gz || exit 1
tar -xf ../../../$ZLIB.tar.gz || exit 1
tar -xf ../../../$PCRE.tar.gz || exit 1
cd ../..

cd objs/lib/$OPENSSL || exit 1
patch -p1 < ../../../patches/openssl-3.5.5-sess_set_get_cb_yield.patch || exit 1
cd ../../..

# Patch nginx's auto/lib/openssl/make to force mingw64 target.
# This script runs from inside openresty-<ver>/ (CI working-directory),
# and bundle/ is populated by the "Prepare bundle" step (Makefile downloads
# nginx tarball and extracts it under bundle/).
# We patch here instead of in the repo because .gitignore has openresty-*
# which blocks committing any files under the openresty source tree.
echo "==> Patching nginx auto/lib/openssl/make for mingw64 target..."
NGINX_MAKE=$(echo bundle/nginx-*/auto/lib/openssl/make 2>/dev/null)
if [ ! -f "$NGINX_MAKE" ]; then
    # Fallback: try absolute path relative to repo root
    REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
    NGINX_MAKE=$(echo "$REPO_ROOT"/openresty-*/bundle/nginx-*/auto/lib/openssl/make 2>/dev/null)
fi
if [ -f "$NGINX_MAKE" ]; then
    # The original nginx auto/lib/openssl/make has this line:
    #   && ./config --prefix=$ngx_prefix no-shared no-threads $OPENSSL_OPT \
    # On MSYS2/MinGW we need to use ./Configure mingw64 instead of ./config
    # to avoid OpenSSL auto-detecting VC-WIN64A (which requires NASM).
    sed -i 's|\&\& \./config --prefix=|\&\& ./Configure mingw64 --prefix=|' "$NGINX_MAKE"
    grep -q 'Configure mingw64' "$NGINX_MAKE" \
        && echo "OK: $NGINX_MAKE patched for mingw64" \
        || { echo "ERROR: failed to patch $NGINX_MAKE"; exit 1; }
else
    echo "ERROR: cannot find nginx auto/lib/openssl/make at $NGINX_MAKE"
    echo "Ensure 'make' (Prepare bundle step) has been run first."
    exit 1
fi

./configure \
    --with-cc=gcc \
    --platform=msys \
    --prefix= \
    --with-cc-opt='-DFD_SETSIZE=1024' \
    --sbin-path=nginx.exe \
    --with-pcre-jit \
    --without-http_rds_json_module \
    --without-http_rds_csv_module \
    --without-lua_rds_parser \
    --with-ipv6 \
    --with-stream \
    --with-stream_ssl_module \
    --with-stream_ssl_preread_module \
    --with-http_v2_module \
    --without-mail_pop3_module \
    --without-mail_imap_module \
    --without-mail_smtp_module \
    --with-http_stub_status_module \
    --with-http_realip_module \
    --with-http_addition_module \
    --with-http_auth_request_module \
    --with-http_secure_link_module \
    --with-http_random_index_module \
    --with-http_gzip_static_module \
    --with-http_sub_module \
    --with-http_dav_module \
    --with-http_flv_module \
    --with-http_mp4_module \
    --with-http_gunzip_module \
    --with-select_module \
    --with-luajit-xcflags="-DLUAJIT_NUMMODE=2 -DLUAJIT_ENABLE_LUA52COMPAT" \
    --with-pcre=objs/lib/$PCRE \
    --with-zlib=objs/lib/$ZLIB \
    --with-openssl=objs/lib/$OPENSSL \
    -j$JOBS || exit 1

make -j$JOBS || exit 1

# Create empty resty.index for Windows CI where SKIP_RESTYDOC=1
# (restydoc-index is skipped to avoid Perl/pod2text compatibility issues)
mkdir -p build
touch build/resty.index
mkdir -p build/pod

exec make install

