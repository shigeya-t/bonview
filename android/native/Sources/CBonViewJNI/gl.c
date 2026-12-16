// OpenGL ES 3.0 renderer for I420 pictures: three single-channel textures, converted to RGB in
// the fragment shader with the picture's matrix and range, letterboxed into the surface.
#include <GLES3/gl3.h>
#include <android/log.h>
#include <stdlib.h>
#include "bonview_jni.h"

#define LOG(...) __android_log_print(ANDROID_LOG_WARN, "BonViewGL", __VA_ARGS__)

struct BVRenderer {
    GLuint program, vao, vbo;
    GLuint tex[3];
    GLint uMatrix, uOffset;
    int width, height, displayWidth;
    int matrix, fullRange;
    int hasPicture;
};

static const char *vertexSource =
    "#version 300 es\n"
    "layout(location = 0) in vec2 pos;\n"
    "layout(location = 1) in vec2 uv;\n"
    "out vec2 tc;\n"
    "void main() { gl_Position = vec4(pos, 0.0, 1.0); tc = uv; }\n";

static const char *fragmentSource =
    "#version 300 es\n"
    "precision mediump float;\n"
    "in vec2 tc;\n"
    "uniform sampler2D ty, tu, tv;\n"
    "uniform mat3 yuv2rgb;\n"
    "uniform vec3 offset;\n"
    "out vec4 color;\n"
    "void main() {\n"
    "  vec3 yuv = vec3(texture(ty, tc).r, texture(tu, tc).r, texture(tv, tc).r) - offset;\n"
    "  color = vec4(clamp(yuv2rgb * yuv, 0.0, 1.0), 1.0);\n"
    "}\n";

static GLuint compile(GLenum type, const char *src) {
    GLuint s = glCreateShader(type);
    glShaderSource(s, 1, &src, NULL);
    glCompileShader(s);
    GLint ok = 0;
    glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        char log[512];
        glGetShaderInfoLog(s, sizeof log, NULL, log);
        LOG("shader: %s", log);
        glDeleteShader(s);
        return 0;
    }
    return s;
}

BVRenderer *bvgl_create(void) {
    BVRenderer *r = calloc(1, sizeof *r);
    if (!r) return NULL;
    GLuint vs = compile(GL_VERTEX_SHADER, vertexSource), fs = compile(GL_FRAGMENT_SHADER, fragmentSource);
    if (!vs || !fs) { free(r); return NULL; }
    r->program = glCreateProgram();
    glAttachShader(r->program, vs);
    glAttachShader(r->program, fs);
    glLinkProgram(r->program);
    glDeleteShader(vs);
    glDeleteShader(fs);
    glUseProgram(r->program);
    glUniform1i(glGetUniformLocation(r->program, "ty"), 0);
    glUniform1i(glGetUniformLocation(r->program, "tu"), 1);
    glUniform1i(glGetUniformLocation(r->program, "tv"), 2);
    r->uMatrix = glGetUniformLocation(r->program, "yuv2rgb");
    r->uOffset = glGetUniformLocation(r->program, "offset");

    // A full-surface quad (triangle strip); the viewport does the letterboxing.
    static const GLfloat quad[] = {
        -1, -1, 0, 1,
         1, -1, 1, 1,
        -1,  1, 0, 0,
         1,  1, 1, 0,
    };
    glGenVertexArrays(1, &r->vao);
    glBindVertexArray(r->vao);
    glGenBuffers(1, &r->vbo);
    glBindBuffer(GL_ARRAY_BUFFER, r->vbo);
    glBufferData(GL_ARRAY_BUFFER, sizeof quad, quad, GL_STATIC_DRAW);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 4 * sizeof(GLfloat), (void *)0);
    glVertexAttribPointer(1, 2, GL_FLOAT, GL_FALSE, 4 * sizeof(GLfloat), (void *)(2 * sizeof(GLfloat)));
    glEnableVertexAttribArray(0);
    glEnableVertexAttribArray(1);

    glGenTextures(3, r->tex);
    for (int i = 0; i < 3; i++) {
        glBindTexture(GL_TEXTURE_2D, r->tex[i]);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    }
    return r;
}

void bvgl_destroy(BVRenderer *r) {
    if (!r) return;
    glDeleteTextures(3, r->tex);
    glDeleteBuffers(1, &r->vbo);
    glDeleteVertexArrays(1, &r->vao);
    glDeleteProgram(r->program);
    free(r);
}

void bvgl_forget(BVRenderer *r) {
    free(r);
}

static void uploadPlane(GLuint tex, const uint8_t *data, int stride, int w, int h, int sizeChanged) {
    glBindTexture(GL_TEXTURE_2D, tex);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
    glPixelStorei(GL_UNPACK_ROW_LENGTH, stride);
    if (sizeChanged) {
        glTexImage2D(GL_TEXTURE_2D, 0, GL_R8, w, h, 0, GL_RED, GL_UNSIGNED_BYTE, data);
    } else {
        glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, w, h, GL_RED, GL_UNSIGNED_BYTE, data);
    }
    glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
}

void bvgl_upload(BVRenderer *r, const uint8_t *y, int yStride, const uint8_t *u, int uStride,
                 const uint8_t *v, int vStride, int width, int height, int displayWidth,
                 int matrix, bool fullRange) {
    if (!r || !y || !u || !v || width <= 0 || height <= 0) return;
    int cw = (width + 1) / 2, ch = (height + 1) / 2;
    // GL reads `stride` bytes per row: a shorter one would read past the plane.
    if (yStride < width || uStride < cw || vStride < cw) return;
    int sizeChanged = !r->hasPicture || width != r->width || height != r->height;
    uploadPlane(r->tex[0], y, yStride, width, height, sizeChanged);
    uploadPlane(r->tex[1], u, uStride, cw, ch, sizeChanged);
    uploadPlane(r->tex[2], v, vStride, cw, ch, sizeChanged);
    r->width = width;
    r->height = height;
    r->displayWidth = displayWidth > 0 ? displayWidth : width;
    r->matrix = matrix;
    r->fullRange = fullRange;
    r->hasPicture = 1;
}

/// Column-major YUV → RGB for the matrix, scaled for video range.
static void conversion(int matrix, int fullRange, GLfloat m[9], GLfloat offset[3]) {
    double kr, kb;
    switch (matrix) {
    case BV_MATRIX_BT709: kr = 0.2126; kb = 0.0722; break;
    case BV_MATRIX_BT2020: kr = 0.2627; kb = 0.0593; break;
    default: kr = 0.299; kb = 0.114; break;
    }
    double kg = 1 - kr - kb;
    double ys = fullRange ? 1.0 : 255.0 / 219.0, cs = fullRange ? 1.0 : 255.0 / 224.0;
    double rv = 2 * (1 - kr) * cs, bu = 2 * (1 - kb) * cs;
    double gu = -bu * kb / kg, gv = -rv * kr / kg;
    // column 0: Y, column 1: U, column 2: V
    m[0] = ys; m[1] = ys; m[2] = ys;
    m[3] = 0;  m[4] = gu; m[5] = bu;
    m[6] = rv; m[7] = gv; m[8] = 0;
    offset[0] = fullRange ? 0 : 16.0 / 255.0;
    offset[1] = 128.0 / 255.0;
    offset[2] = 128.0 / 255.0;
}

void bvgl_draw(BVRenderer *r, int sw, int sh) {
    glViewport(0, 0, sw, sh);
    glClearColor(0, 0, 0, 1);
    glClear(GL_COLOR_BUFFER_BIT);
    if (!r || !r->hasPicture || sw <= 0 || sh <= 0) return;
    // Fit the picture's display shape into the surface.
    double pa = (double)r->displayWidth / r->height, sa = (double)sw / sh;
    int w = sw, h = sh;
    if (pa > sa) h = (int)(sw / pa + 0.5); else w = (int)(sh * pa + 0.5);
    glViewport((sw - w) / 2, (sh - h) / 2, w, h);
    GLfloat m[9], off[3];
    conversion(r->matrix, r->fullRange, m, off);
    glUseProgram(r->program);
    glUniformMatrix3fv(r->uMatrix, 1, GL_FALSE, m);
    glUniform3fv(r->uOffset, 1, off);
    for (int i = 0; i < 3; i++) {
        glActiveTexture(GL_TEXTURE0 + i);
        glBindTexture(GL_TEXTURE_2D, r->tex[i]);
    }
    // The VAO bound in bvgl_create stays bound: the context is this renderer's alone (binding it
    // again every frame only makes the emulator's GL log "set vao to self").
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
}
