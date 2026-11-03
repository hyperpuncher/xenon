package main

import p "../playback"
import "core:encoding/json"
import "core:math"

Native_Audio_Info :: struct {
	channels:  i32,
	frequency: f64, // kHz, not Hz.
	format:    string `json:",omitempty"`,
	profile:   union {
		i32,
	} `json:",omitempty"`,
}

// Native spelling and zero values are part of the existing load contract.
Native_Load_Request :: struct {
	args: [1]struct {
		mediaTransportType: string,
		option:             struct {
			appId:                 string,
			queryPosition:         bool,
			transmission:          struct {
				trickType: string,
			},
			externalStreamingInfo: struct {
				contents:         struct {
					format, provider:              string,
					codec:                         struct {
						video, audio: string,
					},
					esInfo:                        struct {
						pauseAtDecodeTime, seperatedPTS:                       bool,
						ptsToDecode:                                           i64, // Nanoseconds; native Seek.position uses milliseconds.
						videoWidth, videoHeight, videoFpsValue, videoFpsScale: i32,
					},
					aacInfo, ac3PlusInfo, dtsInfo: union {
						Native_Audio_Info,
					} `json:",omitempty"`,
				},
				restartStreaming: bool,
				totalStreamSize:  int, // Preserve the inherited value; its unit is not verified.
				bufferingCtrInfo: struct {
					preBufferByte, bufferMinLevel, bufferMaxLevel: int,
					qBufferLevelAudio, qBufferLevelVideo:          int,
					srcBufferLevelAudio:                           struct {
						minimum, maximum: int,
					},
					srcBufferLevelVideo:                           struct {
						minimum, maximum: int,
					},
				},
			},
			adaptiveStreaming:     struct {
				audioOnly:           bool,
				maxWidth, maxHeight: i32,
				maxFrameRate:        f64,
			},
		},
	},
}

native_load_request :: proc(app_id: string, info: p.Info, target: f64) -> ([]u8, bool) {
	request: Native_Load_Request
	request.args[0].mediaTransportType = "BUFFERSTREAM"
	option := &request.args[0].option
	option.appId = app_id
	option.transmission.trickType = "client-side"
	option.adaptiveStreaming = {
		maxWidth     = info.width,
		maxHeight    = info.height,
		maxFrameRate = math.round(f64(info.fps_num) / f64(info.fps_den) * 1e6) / 1e6,
	}
	stream := &option.externalStreamingInfo
	stream.totalStreamSize = 256
	stream.bufferingCtrInfo.srcBufferLevelAudio = {
		minimum = 1024,
		maximum = 1048576,
	}
	stream.bufferingCtrInfo.srcBufferLevelVideo = {
		minimum = 1024,
		maximum = 8388608,
	}
	contents := &stream.contents
	contents.format, contents.provider = "RAW", "Chrome"
	contents.codec = {
		video = p.video_name(info.video_codec),
		audio = p.audio_name(info.audio_codec),
	}
	contents.esInfo = {
		seperatedPTS  = true,
		ptsToDecode   = i64(target * 1e9),
		videoWidth    = info.width,
		videoHeight   = info.height,
		videoFpsValue = info.fps_num,
		videoFpsScale = info.fps_den,
	}
	audio := Native_Audio_Info {
		channels  = info.channels,
		frequency = f64(info.sample_rate) / 1000,
	}
	switch info.audio_codec {
	case 1:
		audio.format, audio.profile = "adts", i32(2)
		contents.aacInfo = audio
	case 3:
		if info.audio_profile == 30 {audio.channels += 2}
		contents.ac3PlusInfo = audio
	case 4:
		contents.dtsInfo = audio
	}
	data, err := json.marshal(request)
	return data, err == nil
}
