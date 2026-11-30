// The selected element, drawn over itself: pulled a hair towards the camera
// so it wins the depth test against the same triangles in their own material,
// without rebuilding the model to leave them out.
void MAIN()
{
    // A millimetre towards the camera wins the depth test against the same
    // triangles, without the clip-space nudge that leapt in front of a nearer
    // wall once the building filled the view.
    vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
    vec3 toCamera = CAMERA_POSITION - world;
    float len = length(toCamera);
    if (len > 1e-4)
        world += toCamera / len * 0.001;
    POSITION = VIEWPROJECTION_MATRIX * vec4(world, 1.0);
}
