set -eu
export MACOSX_DEPLOYMENT_TARGET=14.0
url=https://ffmpeg.org/releases/ffmpeg-9.0.1.tar.xz
test -f ffmpeg.tar.xz || curl -fLsS --retry 2 -o ffmpeg.tar.xz "$url"
echo 'cf38e0e28c7e5605942c4a77755349b0145804a397af37eb1fb4c77cb237f635  ffmpeg.tar.xz'|shasum -a256 -c -
tar -xf ffmpeg.tar.xz
cd ffmpeg-9.0.1
./configure --prefix=/media --disable-autodetect --disable-doc --disable-debug --disable-network --disable-ffplay --disable-avdevice --disable-gpl --disable-nonfree --disable-encoders --enable-encoder=pcm_s16le,pcm_f32le,mjpeg,aac,flac,pcm_s24le --disable-protocols --enable-protocol=file,pipe,fd --disable-bsfs --enable-bsf=aac_adtstoasc,h264_mp4toannexb,hevc_mp4toannexb,extract_extradata --disable-filters --enable-filter=aresample,scale,format,fps,anull,null,atrim,trim,transpose,hflip,vflip,rotate,afade,pan,volume,asetpts,setpts,amix,concat,crop,pad,setsar --disable-muxers --enable-muxer=wav,image2,image2pipe,mjpeg,pcm_s16le,pcm_f32le,ipod,mp4,mov,matroska,webm,flac,null --enable-shared --disable-static --install-name-dir=@rpath --extra-ldflags='-Wl,-rpath,@executable_path/../lib'
make -j10
make install DESTDIR="$PWD/.."
