# flutter_gemma pulls in MediaPipe, which refers to two protobuf classes that are not in the
# app. They are never used at run time; R8 only needs to be told not to stop the build.
# (Taken from the missing_rules.txt that R8 wrote when the release build failed.)
-dontwarn com.google.mediapipe.proto.CalculatorProfileProto$CalculatorProfile
-dontwarn com.google.mediapipe.proto.GraphTemplateProto$CalculatorGraphTemplate
