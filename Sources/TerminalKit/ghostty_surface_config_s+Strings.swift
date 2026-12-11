internal import GhosttyKit

// Points the config at C strings that live only while `body` runs.
extension ghostty_surface_config_s {
    mutating func withStrings<T>(
        workingDirectory: String?,
        command: String?,
        environment: [String: String],
        _ body: (inout ghostty_surface_config_s) -> T
    ) -> T {
        withOptionalCString(workingDirectory) { cwd in
            self.working_directory = cwd
            return withOptionalCString(command) { cmd in
                self.command = cmd
                let keys = Array(environment.keys)
                let values = Array(environment.values)
                return keys.withCStrings { keyPtrs in
                    values.withCStrings { valuePtrs in
                        var envVars = (0..<keys.count).map {
                            ghostty_env_var_s(key: keyPtrs[$0], value: valuePtrs[$0])
                        }
                        return envVars.withUnsafeMutableBufferPointer { buf in
                            self.env_vars = buf.baseAddress
                            self.env_var_count = keys.count
                            return body(&self)
                        }
                    }
                }
            }
        }
    }
}
