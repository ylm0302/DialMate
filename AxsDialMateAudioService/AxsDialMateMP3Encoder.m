#import "AxsDialMateMP3Encoder.h"
#import "lame/lame.h"
#import <math.h>
#import <stdio.h>
#import <stdint.h>
#import <string.h>
#import <sys/stat.h>
#import <unistd.h>

static inline int16_t axs_dialmate_clampInt16(double sample) {
    if (sample > 32767.0) return 32767;
    if (sample < -32768.0) return -32768;
    return (int16_t)llround(sample);
}

static inline void axs_dialmate_mixSample(int16_t down, int16_t up,
                                          BOOL hasDown, BOOL hasUp,
                                          AxsDialMateRecordFormat format,
                                          int16_t *leftOut, int16_t *rightOut) {
    if (format == AxsDialMateRecordFormatSplitStereoMP3) {
        *leftOut = hasUp ? up : 0;
        *rightOut = hasDown ? down : 0;
        return;
    }
    if (hasDown && hasUp) {
        // Balanced stereo mix: both participants loud & clear in both ears with natural spatial separation.
        double d = (double)down;
        double u = (double)up;
        *leftOut = axs_dialmate_clampInt16(d * 0.85 + u * 0.65);
        *rightOut = axs_dialmate_clampInt16(d * 0.65 + u * 0.85);
    } else if (hasDown) {
        *leftOut = down;
        *rightOut = down;
    } else if (hasUp) {
        *leftOut = up;
        *rightOut = up;
    } else {
        *leftOut = 0;
        *rightOut = 0;
    }
}

static BOOL axs_dialmate_writeWAVHeader(FILE *fp, int sampleRate, uint32_t totalFrames) {
    uint16_t numChannels = 2;
    uint16_t bitsPerSample = 16;
    uint32_t byteRate = (uint32_t)sampleRate * numChannels * (bitsPerSample / 8);
    uint16_t blockAlign = numChannels * (bitsPerSample / 8);
    uint32_t dataSize = totalFrames * blockAlign;
    uint32_t riffSize = 36 + dataSize;
    uint32_t fmtSize = 16;
    uint16_t audioFormat = 1; // PCM
    uint32_t sr = (uint32_t)sampleRate;

    if (fseek(fp, 0, SEEK_SET) != 0) return NO;
    fwrite("RIFF", 1, 4, fp);
    fwrite(&riffSize, 4, 1, fp);
    fwrite("WAVE", 1, 4, fp);
    fwrite("fmt ", 1, 4, fp);
    fwrite(&fmtSize, 4, 1, fp);
    fwrite(&audioFormat, 2, 1, fp);
    fwrite(&numChannels, 2, 1, fp);
    fwrite(&sr, 4, 1, fp);
    fwrite(&byteRate, 4, 1, fp);
    fwrite(&blockAlign, 2, 1, fp);
    fwrite(&bitsPerSample, 2, 1, fp);
    fwrite("data", 1, 4, fp);
    fwrite(&dataSize, 4, 1, fp);
    return ferror(fp) == 0;
}

BOOL axs_dialmate_encodeStereoRecordingFromPCM(NSString *downlinkPCMPath,
                                               NSString *uplinkPCMPath,
                                               NSString *outputPath,
                                               int sampleRate,
                                               AxsDialMateRecordFormat format,
                                               NSString *id3Title,
                                               NSString *id3Artist,
                                               NSTimeInterval *durationOut,
                                               NSError **error) {
    if (!outputPath.length || sampleRate <= 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"com.nelson.dialmate.encoder" code:1
                                     userInfo:@{NSLocalizedDescriptionKey: @"无效的输出路径或采样率"}];
        }
        return NO;
    }

    FILE *downFP = downlinkPCMPath.length ? fopen(downlinkPCMPath.fileSystemRepresentation, "rb") : NULL;
    FILE *upFP = uplinkPCMPath.length ? fopen(uplinkPCMPath.fileSystemRepresentation, "rb") : NULL;

    struct stat stDown = {0}, stUp = {0};
    BOOL hasDown = (downFP != NULL && stat(downlinkPCMPath.fileSystemRepresentation, &stDown) == 0 && stDown.st_size > 0);
    BOOL hasUp = (upFP != NULL && stat(uplinkPCMPath.fileSystemRepresentation, &stUp) == 0 && stUp.st_size > 0);
    if (!hasDown && downFP) { fclose(downFP); downFP = NULL; }
    if (!hasUp && upFP) { fclose(upFP); upFP = NULL; }

    if (!hasDown && !hasUp) {
        if (error) {
            *error = [NSError errorWithDomain:@"com.nelson.dialmate.encoder" code:2
                                     userInfo:@{NSLocalizedDescriptionKey: @"未采集到有效音频数据"}];
        }
        return NO;
    }

    NSString *tmpOut = [outputPath stringByAppendingString:@".tmp"];
    FILE *outFP = fopen(tmpOut.fileSystemRepresentation, "wb");
    if (!outFP) {
        if (downFP) fclose(downFP);
        if (upFP) fclose(upFP);
        if (error) {
            *error = [NSError errorWithDomain:@"com.nelson.dialmate.encoder" code:3
                                     userInfo:@{NSLocalizedDescriptionKey: @"无法创建输出录音文件"}];
        }
        return NO;
    }

    enum { kChunkFrames = 4096 };
    int16_t downBuf[kChunkFrames];
    int16_t upBuf[kChunkFrames];
    int16_t stereoBuf[kChunkFrames * 2];

    uint64_t totalFrames = 0;
    BOOL success = YES;

    if (format == AxsDialMateRecordFormatStereoWAV) {
        axs_dialmate_writeWAVHeader(outFP, sampleRate, 0);
        while (YES) {
            size_t nDown = downFP ? fread(downBuf, sizeof(int16_t), kChunkFrames, downFP) : 0;
            size_t nUp = upFP ? fread(upBuf, sizeof(int16_t), kChunkFrames, upFP) : 0;
            size_t n = nDown > nUp ? nDown : nUp;
            if (n == 0) break;
            for (size_t i = 0; i < n; i++) {
                int16_t d = (i < nDown) ? downBuf[i] : 0;
                int16_t u = (i < nUp) ? upBuf[i] : 0;
                axs_dialmate_mixSample(d, u, hasDown, hasUp, format,
                                       &stereoBuf[i * 2], &stereoBuf[i * 2 + 1]);
            }
            if (fwrite(stereoBuf, sizeof(int16_t) * 2, n, outFP) != n) {
                success = NO;
                break;
            }
            totalFrames += n;
        }
        if (success) {
            success = axs_dialmate_writeWAVHeader(outFP, sampleRate, (uint32_t)totalFrames);
        }
    } else {
        lame_t lame = lame_init();
        if (!lame) {
            success = NO;
        } else {
            lame_set_in_samplerate(lame, sampleRate);
            lame_set_out_samplerate(lame, sampleRate);
            lame_set_num_channels(lame, 2);
            lame_set_mode(lame, STEREO);
            lame_set_brate(lame, 128);
            lame_set_quality(lame, 5);
            lame_set_bWriteVbrTag(lame, 0);
            if (id3Title.length || id3Artist.length) {
                id3tag_init(lame);
                id3tag_v2_only(lame);
                if (id3Title.length) id3tag_set_title(lame, id3Title.UTF8String);
                if (id3Artist.length) id3tag_set_artist(lame, id3Artist.UTF8String);
            }
            if (lame_init_params(lame) < 0) {
                success = NO;
            } else {
                unsigned char mp3Buf[16384];
                while (YES) {
                    size_t nDown = downFP ? fread(downBuf, sizeof(int16_t), kChunkFrames, downFP) : 0;
                    size_t nUp = upFP ? fread(upBuf, sizeof(int16_t), kChunkFrames, upFP) : 0;
                    size_t n = nDown > nUp ? nDown : nUp;
                    if (n == 0) break;
                    for (size_t i = 0; i < n; i++) {
                        int16_t d = (i < nDown) ? downBuf[i] : 0;
                        int16_t u = (i < nUp) ? upBuf[i] : 0;
                        axs_dialmate_mixSample(d, u, hasDown, hasUp, format,
                                               &stereoBuf[i * 2], &stereoBuf[i * 2 + 1]);
                    }
                    int written = lame_encode_buffer_interleaved(lame, stereoBuf, (int)n, mp3Buf, sizeof(mp3Buf));
                    if (written < 0) {
                        success = NO;
                        break;
                    }
                    if (written > 0 && fwrite(mp3Buf, 1, (size_t)written, outFP) != (size_t)written) {
                        success = NO;
                        break;
                    }
                    totalFrames += n;
                }
                if (success) {
                    int flushed = lame_encode_flush(lame, mp3Buf, sizeof(mp3Buf));
                    if (flushed > 0 && fwrite(mp3Buf, 1, (size_t)flushed, outFP) != (size_t)flushed) {
                        success = NO;
                    }
                }
            }
            lame_close(lame);
        }
    }

    if (downFP) fclose(downFP);
    if (upFP) fclose(upFP);
    if (fclose(outFP) != 0) success = NO;

    if (!success || totalFrames == 0) {
        unlink(tmpOut.fileSystemRepresentation);
        if (error && !*error) {
            *error = [NSError errorWithDomain:@"com.nelson.dialmate.encoder" code:4
                                     userInfo:@{NSLocalizedDescriptionKey: @"立体声音频编码失败"}];
        }
        return NO;
    }

    if (rename(tmpOut.fileSystemRepresentation, outputPath.fileSystemRepresentation) != 0) {
        unlink(tmpOut.fileSystemRepresentation);
        if (error) {
            *error = [NSError errorWithDomain:@"com.nelson.dialmate.encoder" code:5
                                     userInfo:@{NSLocalizedDescriptionKey: @"保存录音文件失败"}];
        }
        return NO;
    }
    if (geteuid() == 0) {
        chown(outputPath.fileSystemRepresentation, 501, 501);
    }
    chmod(outputPath.fileSystemRepresentation, 0666);
    if (durationOut) {
        *durationOut = (double)totalFrames / (double)sampleRate;
    }
    return YES;
}
