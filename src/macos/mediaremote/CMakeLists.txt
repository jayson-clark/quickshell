# Loaded into /usr/bin/perl at runtime (see helper.m); not linked into quickshell.
add_library(quickshell-mediaremote SHARED helper.m)
set_target_properties(quickshell-mediaremote PROPERTIES
	PREFIX "lib"
	OUTPUT_NAME "quickshell-mediaremote"
	# Next to the executable in the build tree, so a development build finds it.
	LIBRARY_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/src
	C_VISIBILITY_PRESET hidden
)
target_compile_options(quickshell-mediaremote PRIVATE -fobjc-arc)
target_link_libraries(quickshell-mediaremote PRIVATE "-framework Foundation" "-framework AppKit")
add_dependencies(quickshell quickshell-mediaremote)

install(TARGETS quickshell-mediaremote LIBRARY DESTINATION "Applications/Quickshell.app/Contents/Frameworks")
