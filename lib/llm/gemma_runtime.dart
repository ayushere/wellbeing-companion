// Thin, injectable wrapper around the static flutter_gemma API.
//
// flutter_gemma exposes its functionality through static methods on
// `FlutterGemma` plus instance methods on `InferenceModel` /
// `InferenceModelSession`. Those statics are impossible to mock directly, so we
// hide them behind the [GemmaRuntime] interface. Production code uses
// [FlutterGemmaRuntime]; tests inject a fake (see
// test/llm/on_device_backend_test.dart) and never touch the platform.
//
// This file is the single place in the app that depends on `flutter_gemma`.
// It is not pure Dart (it pulls the plugin, which transitively imports
// package:flutter/foundation) and intentionally so: it is the platform seam.

import 'dart:async';

import 'package:flutter_gemma/flutter_gemma.dart';

/// Injectable abstraction over the on-device Gemma model runtime.
///
/// Keeps [OnDeviceBackend] (and any future caller) testable: the static
/// flutter_gemma API is wrapped so it can be faked. The real implementation is
/// [FlutterGemmaRuntime].
abstract class GemmaRuntime {
  /// Whether an on-device model is installed and currently active, i.e. ready
  /// for [generate] to run without first downloading anything.
  Future<bool> hasModel();

  /// Downloads and installs the model at [url], yielding progress as integer
  /// percentages in the range 0..100.
  ///
  /// [hfToken] is an optional HuggingFace token for gated model downloads. It
  /// is never hardcoded; the caller supplies it (or null for ungated models).
  ///
  /// The returned stream completes when installation finishes (after emitting a
  /// final `100`) and emits an error if the download/installation fails.
  Stream<int> downloadModel({required String url, String? hfToken});

  /// Runs on-device inference for [userPrompt] under [systemPrompt] and returns
  /// the raw model text.
  ///
  /// [maxTokens] bounds the model's context size for this run.
  ///
  /// Throws [StateError] if no model is installed/active.
  Future<String> generate({
    required String systemPrompt,
    required String userPrompt,
    int maxTokens = 1024,
  });
}

/// Real [GemmaRuntime] backed by flutter_gemma 0.13.6.
///
/// NOTE: device validation is pending — this path needs native MediaPipe and a
/// downloaded model, which cannot run in the current dev environment (no
/// Xcode/Android Studio here). The logic that consumes it ([OnDeviceBackend])
/// is unit-tested through a fake [GemmaRuntime]; this class itself is exercised
/// only on a real device.
class FlutterGemmaRuntime implements GemmaRuntime {
  /// Creates the production runtime. Stateless; safe to construct per use.
  const FlutterGemmaRuntime();

  @override
  Future<bool> hasModel() async => FlutterGemma.hasActiveModel();

  @override
  Stream<int> downloadModel({required String url, String? hfToken}) {
    // Bridge flutter_gemma's callback-based progress onto a Stream. The install
    // is kicked off lazily in onListen so nothing downloads until subscribed.
    late final StreamController<int> controller;
    controller = StreamController<int>(
      onListen: () async {
        try {
          await FlutterGemma.installModel(
            modelType: ModelType.gemmaIt,
            fileType: ModelFileType.task,
          )
              .fromNetwork(url, token: hfToken)
              .withProgress((progress) {
            if (!controller.isClosed) {
              controller.add(progress);
            }
          }).install();
          // installModel's progress callback does not guarantee a terminal 100,
          // so emit one to signal completion before closing.
          if (!controller.isClosed) {
            controller.add(100);
          }
        } catch (error, stackTrace) {
          if (!controller.isClosed) {
            controller.addError(error, stackTrace);
          }
        } finally {
          await controller.close();
        }
      },
    );
    return controller.stream;
  }

  @override
  Future<String> generate({
    required String systemPrompt,
    required String userPrompt,
    int maxTokens = 1024,
  }) async {
    // Throws StateError if no active model — that is the documented contract.
    final model = await FlutterGemma.getActiveModel(maxTokens: maxTokens);
    InferenceModelSession? session;
    try {
      session = await model.createSession(systemInstruction: systemPrompt);
      await session.addQueryChunk(Message(text: userPrompt, isUser: true));
      return await session.getResponse();
    } finally {
      // Release native resources whether or not generation succeeded.
      await session?.close();
      await model.close();
    }
  }
}
