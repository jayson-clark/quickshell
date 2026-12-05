qt_add_executable(quickshell main.cpp)

if (APPLE)
	# Installed as Quickshell.app, so macOS has one stable identity to grant permissions to
	# (and the bundle to reveal in System Settings). bin/quickshell and bin/qs point into it.
	set(QS_APP_DIR "Applications/Quickshell.app/Contents")
	install(TARGETS quickshell RUNTIME DESTINATION ${QS_APP_DIR}/MacOS)
	install(FILES ${CMAKE_BINARY_DIR}/Info.plist DESTINATION ${QS_APP_DIR})
	install(FILES ${CMAKE_SOURCE_DIR}/assets/macos/PkgInfo DESTINATION ${QS_APP_DIR})
	install(FILES ${CMAKE_SOURCE_DIR}/assets/macos/quickshell.icns DESTINATION ${QS_APP_DIR}/Resources)
	install(CODE "
		file(MAKE_DIRECTORY \$ENV{DESTDIR}${CMAKE_INSTALL_FULL_BINDIR})
		execute_process(COMMAND ${CMAKE_COMMAND} -E create_symlink
			../${QS_APP_DIR}/MacOS/quickshell
			\$ENV{DESTDIR}${CMAKE_INSTALL_FULL_BINDIR}/quickshell
		)
	")
else()
	install(TARGETS quickshell RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
endif()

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
