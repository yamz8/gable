import QtQuick
import QtQuick3D
import Gable

// The model in 3D: orbit with the left button, pan with the right or middle
// button (or Shift and the left), zoom with the wheel towards what's under
// the pointer, and click an element to select it.
Item {
    id: root

    // The backend under a name of its own, since MeshGeometry has a
    // `backend` property that would shadow the context property.
    readonly property var source: backend
    property real yaw: -35
    property real pitch: -25
    property real distance: 10
    property vector3d target: Qt.vector3d(0, 0, 0)
    readonly property real fieldOfView: 50
    readonly property real radius: Math.max(0.5, backend.modelRadius)
    readonly property real sceneRadius: Math.max(radius, backend.sceneRadius)
    readonly property real sectionEnabled: backend.sectionAxis !== Backend.NoSection ? 1 : 0
    readonly property vector4d sectionPlane: backend.sectionPlane
    property bool showSectionPlane: false
    property bool movingSection: false

    Connections {
        target: backend
        function onSectionChanged() {
            root.showSectionPlane = true
            sectionPlaneTimer.restart()
        }
    }
    Timer {
        id: sectionPlaneTimer
        interval: 1200
        onTriggered: root.showSectionPlane = root.movingSection
    }

    function clamp(value, low, high) { return Math.max(low, Math.min(high, value)) }

    // The distance at which a sphere of this radius fills the view.
    function fitDistance(r) {
        const half = fieldOfView / 2 * Math.PI / 180
        const aspect = Math.max(0.2, Math.min(1, width / Math.max(1, height)))
        return Math.max(0.5, r) / Math.sin(half) / aspect * 0.9
    }

    function frame(center, r) {
        frameAnimation.stop()
        targetAnimation.to = center
        distanceAnimation.to = fitDistance(r)
        frameAnimation.start()
    }

    function frameModel() { frame(backend.modelCenter, radius) }

    function frameSelection() {
        if (backend.selectedElement >= 0)
            frame(backend.selectionCenter, Math.max(0.3, backend.selectionRadius))
        else
            frameModel()
    }

    function setView(newYaw, newPitch) {
        yaw = newYaw
        pitch = newPitch
        frameModel()
    }

    function resetView() { setView(-35, -25) }

    function orbit(dYaw, dPitch) {
        yaw = (yaw + dYaw) % 360
        pitch = clamp(pitch + dPitch, -89.9, 89.9)
    }

    function zoom(factor, x, y) {
        frameAnimation.stop()
        const newDistance = clamp(distance * factor, radius * 0.002 + 0.05, sceneRadius * 40)
        // What the clamp leaves of the step; at the limit nothing moves.
        const actual = newDistance / distance
        if (x !== undefined && actual !== 1) {
            // Towards the point under the pointer, which then stays put on
            // screen: the target moves as far towards it as the camera does.
            const r = ray(x, y)
            const hit = backend.hitPoint(r.near, r.far)
            if (hit !== undefined && hit !== null)
                target = target.plus(hit.minus(target).times(1 - actual))
        }
        distance = newDistance
    }

    // The camera's axes in the scene, from the same yaw-then-pitch the
    // nodes below apply. Computed here rather than asked of the camera, so
    // a click maps to the right ray even before a frame has been drawn.
    function rotate(v) {
        const p = pitch * Math.PI / 180, a = yaw * Math.PI / 180
        const y1 = v.y * Math.cos(p) - v.z * Math.sin(p)
        const z1 = v.y * Math.sin(p) + v.z * Math.cos(p)
        return Qt.vector3d(v.x * Math.cos(a) + z1 * Math.sin(a), y1, -v.x * Math.sin(a) + z1 * Math.cos(a))
    }

    function pan(dx, dy) {
        frameAnimation.stop()
        const metresPerPixel = 2 * distance * Math.tan(fieldOfView / 2 * Math.PI / 180) / Math.max(1, height)
        const right = rotate(Qt.vector3d(1, 0, 0)), up = rotate(Qt.vector3d(0, 1, 0))
        target = target.minus(right.times(dx * metresPerPixel)).plus(up.times(dy * metresPerPixel))
    }

    function ray(x, y) {
        const tanHalf = Math.tan(fieldOfView / 2 * Math.PI / 180)
        const u = (2 * x / Math.max(1, width) - 1) * tanHalf * width / Math.max(1, height)
        const v = (1 - 2 * y / Math.max(1, height)) * tanHalf
        const eye = target.plus(rotate(Qt.vector3d(0, 0, distance)))
        const direction = rotate(Qt.vector3d(u, v, -1))
        return { near: eye, far: eye.plus(direction) }
    }

    function selectAt(x, y) {
        const r = ray(x, y)
        backend.selectAt(r.near, r.far)
    }

    Connections {
        target: backend
        function onMeshChanged() {
            root.yaw = -35
            root.pitch = -25
            root.target = backend.modelCenter
            root.distance = root.fitDistance(root.radius)
        }
    }

    ParallelAnimation {
        id: frameAnimation
        PropertyAnimation { id: targetAnimation; target: root; property: "target"; duration: 260; easing.type: Easing.OutCubic }
        NumberAnimation { id: distanceAnimation; target: root; property: "distance"; duration: 260; easing.type: Easing.OutCubic }
    }

    View3D {
        id: view
        anchors.fill: parent
        camera: camera

        environment: SceneEnvironment {
            // A light theme's paper background swallows the near-white materials
            // IFC files usually ship, so the viewport sits a step darker.
            clearColor: theme.light ? Qt.darker(theme.background, 1.4) : theme.background
            backgroundMode: SceneEnvironment.Color
            antialiasingMode: SceneEnvironment.MSAA
            antialiasingQuality: SceneEnvironment.High
        }

        Node {
            position: root.target
            eulerRotation.y: root.yaw

            Node {
                eulerRotation.x: root.pitch

                PerspectiveCamera {
                    id: camera
                    z: root.distance
                    fieldOfView: root.fieldOfView
                    clipNear: Math.max(0.01, root.distance / 500)
                    clipFar: root.distance + root.target.length() + root.sceneRadius * 2 + 100

                    // A headlight, so the side being looked at is never dark.
                    DirectionalLight {
                        eulerRotation.x: -12
                        eulerRotation.y: 18
                        brightness: theme.light ? 1.05 : 0.75
                        ambientColor: Qt.tint(theme.light ? Qt.rgba(0.45, 0.45, 0.47, 1) : Qt.rgba(0.22, 0.22, 0.24, 1),
                                              Qt.alpha(theme.foreground, 0.12))
                    }
                }
            }
        }

        // The sky: high and to one side, tinted with the theme's foreground,
        // so walls facing different ways read apart.
        DirectionalLight {
            eulerRotation.x: -55
            eulerRotation.y: 35
            brightness: 0.55
            color: Qt.tint("white", Qt.alpha(theme.foreground, 0.25))
        }

        Repeater3D {
            model: backend.materials
            delegate: Model {
                required property var modelData
                required property int index
                readonly property bool translucent: modelData.opacity < 0.999
                geometry: MeshGeometry {
                    id: batch
                    backend: root.source
                    material: index
                }
                visible: batch.vertexCount > 0
                materials: CustomMaterial {
                    property color baseColor: Qt.alpha(modelData.color, modelData.opacity)
                    property real sectionEnabled: root.sectionEnabled
                    property vector4d sectionPlane: root.sectionPlane
                    shadingMode: CustomMaterial.Shaded
                    cullMode: Material.NoCulling
                    sourceBlend: translucent ? CustomMaterial.SrcAlpha : CustomMaterial.NoBlend
                    destinationBlend: translucent ? CustomMaterial.OneMinusSrcAlpha : CustomMaterial.NoBlend
                    fragmentShader: "qrc:/model.frag"
                }
            }
        }

        Model {
            visible: root.source.selectedElement >= 0
            geometry: MeshGeometry {
                backend: root.source
                element: root.source.selectedElement
            }
            materials: CustomMaterial {
                property color accent: theme.accent
                property real sectionEnabled: root.sectionEnabled
                property vector4d sectionPlane: root.sectionPlane
                shadingMode: CustomMaterial.Shaded
                cullMode: Material.NoCulling
                vertexShader: "qrc:/selection.vert"
                fragmentShader: "qrc:/selection.frag"
            }
        }

        // The section plane itself, shown while it moves so it's clear where
        // the cut is.
        Model {
            source: "#Rectangle"
            visible: root.sectionEnabled > 0.5 && root.showSectionPlane
            position: backend.sectionCenter
            scale: Qt.vector3d(backend.sectionSize / 100, backend.sectionSize / 100, 1)
            eulerRotation: backend.sectionAxis === Backend.Plan ? Qt.vector3d(-90, 0, 0)
                         : backend.sectionAxis === Backend.AlongX ? Qt.vector3d(0, 90, 0) : Qt.vector3d(0, 0, 0)
            materials: PrincipledMaterial {
                baseColor: theme.accent
                opacity: 0.14
                alphaMode: PrincipledMaterial.Blend
                lighting: PrincipledMaterial.NoLighting
                cullMode: Material.NoCulling
                depthDrawMode: Material.NeverDepthDraw
            }
        }
    }

    // X-ray's leftover, drawn without a depth test so the shell is visible
    // around the solid discipline and not only where it happens to be nearer.
    // A transparent View3D is the only way Qt Quick 3D turns the depth test off.
    View3D {
        anchors.fill: parent
        camera: ghostCamera
        visible: ghosts.vertexCount > 0

        environment: SceneEnvironment {
            backgroundMode: SceneEnvironment.Transparent
            depthTestEnabled: false
        }

        Node {
            position: root.target
            eulerRotation.y: root.yaw
            Node {
                eulerRotation.x: root.pitch
                PerspectiveCamera {
                    id: ghostCamera
                    z: root.distance
                    fieldOfView: root.fieldOfView
                    clipNear: Math.max(0.01, root.distance / 500)
                    clipFar: root.distance + root.target.length() + root.sceneRadius * 2 + 100
                }
            }
        }

        Model {
            geometry: MeshGeometry {
                id: ghosts
                backend: root.source
                ghosts: true
            }
            visible: ghosts.vertexCount > 0
            materials: CustomMaterial {
                property color baseColor: Qt.alpha(theme.foreground, 0.12)
                property real sectionEnabled: root.sectionEnabled
                property vector4d sectionPlane: root.sectionPlane
                shadingMode: CustomMaterial.Shaded
                cullMode: Material.NoCulling
                depthDrawMode: Material.NeverDepthDraw
                sourceBlend: CustomMaterial.SrcAlpha
                destinationBlend: CustomMaterial.OneMinusSrcAlpha
                fragmentShader: "qrc:/model.frag"
            }
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        property point last
        property bool dragged: false
        property bool panning: false

        onPressed: (event) => {
            last = Qt.point(event.x, event.y)
            dragged = false
            panning = event.button !== Qt.LeftButton || (event.modifiers & Qt.ShiftModifier)
            // Alt and drag slides the section plane through the building.
            root.movingSection = event.button === Qt.LeftButton && (event.modifiers & Qt.AltModifier)
                && backend.sectionAxis !== Backend.NoSection
            if (root.movingSection)
                root.showSectionPlane = true
        }
        onPositionChanged: (event) => {
            const dx = event.x - last.x, dy = event.y - last.y
            if (!dragged && Math.abs(dx) + Math.abs(dy) < 4)
                return
            dragged = true
            last = Qt.point(event.x, event.y)
            if (root.movingSection)
                backend.sectionPosition = backend.sectionPosition + (dx - dy) / Math.max(1, Math.min(width, height))
            else if (panning)
                root.pan(dx, dy)
            else
                root.orbit(-dx * 0.4, -dy * 0.4)
        }
        onReleased: (event) => {
            if (root.movingSection) {
                root.movingSection = false
                sectionPlaneTimer.restart()
                return
            }
            if (!dragged && event.button === Qt.LeftButton)
                root.selectAt(event.x, event.y)
        }
        onDoubleClicked: (event) => {
            if (event.button === Qt.LeftButton) {
                root.selectAt(event.x, event.y)
                root.frameSelection()
            }
        }
        onWheel: (wheel) => {
            const steps = wheel.angleDelta.y !== 0 ? wheel.angleDelta.y / 120 : wheel.pixelDelta.y / 40
            if (steps !== 0)
                root.zoom(Math.pow(0.85, steps), wheel.x, wheel.y)
        }
    }

    // Touchpad pinches arrive as native zoom gestures.
    PinchHandler {
        target: null
        property real previous: 1
        onActiveChanged: previous = 1
        onActiveScaleChanged: {
            const factor = previous / Math.max(0.01, activeScale)
            previous = activeScale
            root.zoom(factor, centroid.position.x, centroid.position.y)
        }
    }
}
