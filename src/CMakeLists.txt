qt_add_executable(quickshell main.cpp)

install(TARGETS quickshell RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})

if (APPLE)
	# Privacy-sensitive APIs (Bluetooth, Location) terminate processes without usage
	# descriptions, and permission grants are keyed on the bundle identifier. Embedding the
	# Info.plist gives the bare executable both; the app bundle uses the same file.
	set(QS_INFO_PLIST ${CMAKE_BINARY_DIR}/Info.plist)
	configure_file(${CMAKE_SOURCE_DIR}/assets/macos/Info.plist.in ${QS_INFO_PLIST} @ONLY)
	target_link_options(quickshell PRIVATE "LINKER:-sectcreate,__TEXT,__info_plist,${QS_INFO_PLIST}")
	set_property(TARGET quickshell APPEND PROPERTY LINK_DEPENDS ${QS_INFO_PLIST})

	# Re-signs ad-hoc so the signature binds the embedded Info.plist and carries its identifier.
	# Packagers replace this with a real (or self-signed) identity: see QS_CODESIGN_IDENTITY.
	set(QS_CODESIGN_IDENTITY "-" CACHE STRING "codesign identity for the executable (macOS)")
	if (QS_CODESIGN_IDENTITY)
		add_custom_command(TARGET quickshell POST_BUILD
			COMMAND codesign --force --sign "${QS_CODESIGN_IDENTITY}" --identifier org.quickshell $<TARGET_FILE:quickshell>
			VERBATIM
		)
	endif()
endif()

add_subdirectory(build)
add_subdirectory(launch)
add_subdirectory(core)
add_subdirectory(debug)
add_subdirectory(ipc)
add_subdirectory(window)
add_subdirectory(io)
add_subdirectory(widgets)
add_subdirectory(ui)
add_subdirectory(windowmanager)

if (CRASH_HANDLER)
	add_subdirectory(crash)
endif()

if (DBUS)
	add_subdirectory(dbus)
endif()

if (WAYLAND)
	add_subdirectory(wayland)
endif()

if (X11)
	add_subdirectory(x11)
endif()

if (MACOS)
	add_subdirectory(macos)
endif()

if (I3)
	add_subdirectory(x11/i3)
endif()

add_subdirectory(services)

if (BLUETOOTH)
	add_subdirectory(bluetooth)
endif()

if (NETWORK)
	add_subdirectory(network)
endif()
