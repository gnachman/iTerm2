//
//  iTermFileDescriptorServerShared.c
//  iTerm2
//
//  Created by George Nachman on 11/26/19.
//

#include "iTermFileDescriptorServerShared.h"

#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/types.h>
#include <sys/un.h>
#include <syslog.h>
#include <unistd.h>

static int gRunningServer;

// Listen queue limit. A connection stays in the queue until it's accepted, even if the client has hung up,
// and connect() fails with ECONNREFUSED while the queue is full.
static const int kMaxConnections = 16;

void SetRunningServer(void) {
    gRunningServer = 1;
}

void iTermFileDescriptorServerLog(char *format, ...) {
    va_list args;
    va_start(args, format);
    char temp[1000];
    snprintf(temp, sizeof(temp) - 1, "%s(%d) %s", gRunningServer ? "Server" : "ParentServer", getpid(), format);
    vsyslog(LOG_DEBUG, temp, args);
    va_end(args);
}

int iTermFileDescriptorServerAcceptAndClose(int socketFd) {
    int fd = iTermFileDescriptorServerAccept(socketFd);
    if (fd != -1) {
        close(socketFd);
    }
    return fd;
}

int iTermFileDescriptorServerAccept(int socketFd) {
    // incoming unix domain socket connection to get FDs
    struct sockaddr_un remote;
    socklen_t sizeOfRemote = sizeof(remote);
    int connectionFd = -1;
    int savedErrno = 0;
    do {
        FDLog(LOG_DEBUG, "Calling accept()...");
        connectionFd = accept(socketFd, (struct sockaddr *)&remote, &sizeOfRemote);
        // Logging can change errno.
        savedErrno = errno;
        FDLog(LOG_DEBUG, "accept() returned %d error=%s", connectionFd, strerror(savedErrno));
    } while (connectionFd == -1 && savedErrno == EINTR);
    errno = savedErrno;
    return connectionFd;
}

static ssize_t iTermFileDescriptorWriteImpl(int fd,
                                            void *buffer,
                                            size_t bufferSize,
                                            int *errorOut) {
    const ssize_t rc = iTermFileDescriptorServerWrite(fd, buffer, bufferSize);
    if (rc == -1) {
        // Logging can change errno.
        const int savedErrno = errno;
        if (errorOut) {
            *errorOut = savedErrno;
        }
        FDLog(LOG_DEBUG, "iTermFileDescriptorServerWrite failed with %s", strerror(savedErrno));
        errno = savedErrno;
    } else {
        if (errorOut) {
            *errorOut = 0;
        }
        FDLog(LOG_DEBUG, "send %d bytes to client", (int)rc);
    }
    return rc;
}

// Returns number of bytes sent, or -1 for error.
ssize_t iTermFileDescriptorServerWriteLengthAndBuffer(int fd,
                                                      void *buffer,
                                                      size_t bufferSize,
                                                      int *errorOut) {
    unsigned char temp[sizeof(bufferSize)];
    memmove(temp, &bufferSize, sizeof(bufferSize));
    const ssize_t rc = iTermFileDescriptorWriteImpl(fd, temp, sizeof(temp), errorOut);
    if (rc != sizeof(temp)) {
        return rc;
    }

    return iTermFileDescriptorWriteImpl(fd, buffer, bufferSize, errorOut);
}

// Returns -1 on error
ssize_t iTermFileDescriptorServerWriteLengthAndBufferAndFileDescriptor(int connectionFd,
                                                                       void *buffer,
                                                                       size_t bufferSize,
                                                                       int fdToSend,
                                                                       int *errorOut) {
    // Write length
    unsigned char temp[sizeof(bufferSize)];
    memmove(temp, &bufferSize, sizeof(bufferSize));
    ssize_t rc = iTermFileDescriptorWriteImpl(connectionFd, temp, sizeof(temp), errorOut);
    if (rc != sizeof(temp)) {
        return rc;
    }

    // Write message with file descriptor
    rc = iTermFileDescriptorServerSendMessageAndFileDescriptor(connectionFd,
                                                               buffer,
                                                               bufferSize,
                                                               fdToSend);
    if (rc == -1) {
        if (errorOut) {
            *errorOut = errno;
        }
    } else {
        if (errorOut) {
            *errorOut = 0;
        }
    }
    return rc;
}

ssize_t iTermFileDescriptorServerWrite(int fd, void *buffer, size_t bufferSize) {
    assert(bufferSize > 0);
    FDLog(LOG_DEBUG, "Write message of length %d", (int)bufferSize);

    ssize_t rc = -1;
    size_t offset = 0;
    while (offset < bufferSize) {
        do {
            errno = 0;
            rc = write(fd, buffer + offset, bufferSize - offset);
        } while (rc == -1 && errno == EINTR);
        if (rc <= 0) {
            break;
        }
        offset += rc;
    }
    if (rc == -1) {
        // Logging can change errno.
        const int savedErrno = errno;
        FDLog(LOG_DEBUG, "write failed with %s", strerror(savedErrno));
        errno = savedErrno;
    } else {
        FDLog(LOG_DEBUG, "write %d bytes to server", (int)rc);
    }
    return rc <= 0 ? rc : offset;
}

ssize_t iTermFileDescriptorClientWrite(int fd, const void *buffer, size_t bufferSize) {
    ssize_t rc = -1;
    size_t totalWritten = 0;
    while (totalWritten < bufferSize) {
        int savedErrno = 0;
        do {
            errno = 0;
            const size_t bytesToWrite = bufferSize - totalWritten;
            rc = write(fd, (unsigned char *)buffer + totalWritten, bytesToWrite);
            savedErrno = errno;
            FDLog(LOG_DEBUG, "write of %d bytes returned %d, errno=%d", (int)bufferSize, (int)rc, (int)savedErrno);
        } while (rc == -1 && savedErrno == EINTR);
        if (rc <= 0) {
            if (savedErrno == EAGAIN && totalWritten > 0) {
                FDLog(LOG_DEBUG, "write: EAGAIN with totalWritten=%d", (int)totalWritten);
                return totalWritten;
            }
            errno = savedErrno;
            return rc;
        }
        totalWritten += rc;
    }
    return totalWritten;
}

static ssize_t iTermFileDescriptorSendMsg(int connectionFd, const struct msghdr *message) {
    ssize_t rc;
    do {
        rc = sendmsg(connectionFd, message, 0);
    } while (rc == -1 && errno == EINTR);
    return rc;
}

static int iTermFileDescriptorWaitUntilWritable(int fd, void *context) {
    (void)context;
    int writable = 0;
    return iTermSelectForWriting(&fd, 1, &writable, 1) == 1;
}

ssize_t iTermFileDescriptorServerSendMessageAndFileDescriptor(int connectionFd,
                                                              void *buffer,
                                                              size_t bufferSize,
                                                              int fdToSend) {
    return iTermFileDescriptorServerSendMessageAndFileDescriptorWithWaiter(connectionFd,
                                                                         buffer,
                                                                         bufferSize,
                                                                         fdToSend,
                                                                         iTermFileDescriptorWaitUntilWritable,
                                                                         NULL);
}

ssize_t iTermFileDescriptorServerSendMessageAndFileDescriptorWithWaiter(int connectionFd,
                                                                        void *buffer,
                                                                        size_t bufferSize,
                                                                        int fdToSend,
                                                                        iTermFileDescriptorWaitForWritable waitForWritable,
                                                                        void *waiterContext) {
    // sendmsg wants to send the whole buffer atomically so it has a small upper bound on message
    // size. The client-server protocol allows a message to be fragmented as long as the first
    // one has the file descriptor.
    //
    // Despite what the man page says, I have seen sendmsg fail with EMSGSIZE with a buffer
    // size of IOV_MAX. My theory is that the control block can count against that limit in
    // some circumstances.
    //
    // Furthermore, if you try to send an empty message, that will also fail with EMSGSIZE.
    // So we set the limit to one byte.
    const int maxBufferSize = 1;

    if (bufferSize > maxBufferSize) {
        const ssize_t firstResult = iTermFileDescriptorServerSendMessageAndFileDescriptorWithWaiter(connectionFd,
                                                                                                    buffer,
                                                                                                    maxBufferSize,
                                                                                                    fdToSend,
                                                                                                    waitForWritable,
                                                                                                    waiterContext);
        if (firstResult <= 0) {
            return firstResult;
        }
        ssize_t remainingSize = bufferSize;
        remainingSize -= firstResult;
        assert(remainingSize > 0);

        // Now write the remainder. Because this doesn't use sendmsg there's no size limit problem.
        int error = 0;
        const ssize_t secondResult = iTermFileDescriptorWriteImpl(connectionFd,
                                                                  buffer + maxBufferSize,
                                                                  remainingSize,
                                                                  &error);
        if (secondResult <= 0) {
            return secondResult;
        }
        return bufferSize;
    }

    struct msghdr message;
    memset(&message, 0, sizeof(message));

    iTermFileDescriptorControlMessage controlMessage;
    memset(&controlMessage, 0, sizeof(controlMessage));

    message.msg_control = controlMessage.control;
    message.msg_controllen = sizeof(controlMessage.control);

    struct cmsghdr *messageHeader = CMSG_FIRSTHDR(&message);
    messageHeader->cmsg_len = CMSG_LEN(sizeof(int));
    messageHeader->cmsg_level = SOL_SOCKET;
    messageHeader->cmsg_type = SCM_RIGHTS;
    *((int *) CMSG_DATA(messageHeader)) = fdToSend;

    message.msg_name = NULL;
    message.msg_namelen = 0;

    struct iovec iov[1];
    iov[0].iov_base = buffer;
    iov[0].iov_len = bufferSize;
    if (bufferSize > 0) {
        message.msg_iov = iov;
        message.msg_iovlen = 1;
    } else {
        message.msg_iov = NULL;
        message.msg_iovlen = 0;
    }

    FDLog(LOG_DEBUG, "Send message of length %d, iovlen=%d along with file descriptor %d",
          (int)bufferSize, (int)message.msg_iovlen, fdToSend);

    ssize_t rc = iTermFileDescriptorSendMsg(connectionFd, &message);
    if (rc == -1 && errno == EMSGSIZE && bufferSize > 0) {
        // When the peer has not read anything and the socket's buffer is completely full, macOS
        // fails a sendmsg that carries a file descriptor with EMSGSIZE instead of blocking. This
        // happens when the server sends many messages in a row (such as one report per child
        // during the handshake) faster than the client reads them, because the blocking write
        // of the previous message can leave the buffer exactly full. Wait until there is room
        // and try again. Writability means at least the low-water mark (2 KB) is free, which is
        // far more than one byte plus a control message, so a second EMSGSIZE is a real error.
        FDLog(LOG_DEBUG, "sendmsg failed with EMSGSIZE. Waiting for the socket to become writable.");
        if (waitForWritable(connectionFd, waiterContext)) {
            rc = iTermFileDescriptorSendMsg(connectionFd, &message);
        } else {
            errno = EMSGSIZE;
        }
    }
    if (rc >= 0 && rc < bufferSize) {
        // I don't know if this is possible, but you don't want to send the file descriptor
        // more than once or it will create multiple file descriptors in the recipient.
        char *temp = buffer;
        return iTermFileDescriptorServerWrite(connectionFd, temp + rc, bufferSize - rc);
    }
    return rc;
}

// Waits until at least one file descriptor is ready for `events`. This uses poll() because select() can't
// handle file descriptors of FD_SETSIZE or more.
// It doesn't allocate memory, so a forked child can call it. Callers pass only a few file descriptors.
static int iTermPoll(const int *fds, int count, int *results, int wantErrors, short events) {
    assert(count > 0);
    struct pollfd pollFds[count];
    int numberOfValidFds = 0;
    for (int i = 0; i < count; i++) {
        // poll() ignores a negative file descriptor.
        pollFds[i] = (struct pollfd) {
            .fd = fds[i],
            .events = events
        };
        results[i] = 0;
        if (fds[i] >= 0) {
            numberOfValidFds++;
        }
    }

    int n = 0;
    if (numberOfValidFds > 0) {
        int result;
        int theError;
        do {
            FDLog(LOG_DEBUG, "Calling poll...");
            result = poll(pollFds, (nfds_t)count, -1);
            theError = errno;
            FDLog(LOG_DEBUG, "poll returned %d, error = %s", result, strerror(theError));
            // EAGAIN means the kernel was temporarily out of some resource.
        } while (result == -1 && (theError == EINTR || theError == EAGAIN));

        // If the other end hung up or there's an error then reading or writing won't block, so it's ready.
        // That's how select() does it, too.
        short mask = events | POLLHUP | POLLERR;
        if (wantErrors) {
            mask |= POLLNVAL;
        }
        for (int i = 0; result > 0 && i < count; i++) {
            if (pollFds[i].revents & mask) {
                results[i] = 1;
                n++;
            }
        }
        if (result == -1) {
            // Report every file descriptor as ready, like select() did when it failed. Callers that loop
            // would otherwise call this again at once and spin. Reading or writing will fail and they
            // handle that.
            FDLog(LOG_ERR, "poll failed: %s", strerror(theError));
            for (int i = 0; i < count; i++) {
                if (fds[i] >= 0) {
                    results[i] = 1;
                    n++;
                }
            }
        }
    }
    return n;
}

int iTermSelect(int *fds, int count, int *results, int wantErrors) {
    return iTermPoll(fds, count, results, wantErrors, POLLIN);
}

int iTermSelectForWriting(int *fds, int count, int *results, int wantErrors) {
    return iTermPoll(fds, count, results, wantErrors, POLLOUT);
}

static socklen_t SizeTToSockLenT(size_t size) {
    assert(size <= INT32_MAX);
    return (socklen_t)size;
}

int iTermFileDescriptorServerSocketBindListen(const char *path) {
    int socketFd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (socketFd == -1) {
        FDLog(LOG_NOTICE, "socket() failed: %s", strerror(errno));
        return -1;
    }
    // Mask off all permissions for group and other. Only user can use this socket.
    mode_t oldMask = umask(S_IRWXG | S_IRWXO);

    struct sockaddr_un local;
    local.sun_family = AF_UNIX;
    assert((uint64_t)strlen(path) + 1 < (uint64_t)sizeof(local.sun_path));
    strcpy(local.sun_path, path);
    unlink(local.sun_path);
    socklen_t len = SizeTToSockLenT(strlen(local.sun_path)) + SizeTToSockLenT(sizeof(local.sun_family)) + 1;
    if (bind(socketFd, (struct sockaddr *)&local, len) == -1) {
        const int savedErrno = errno;
        FDLog(LOG_NOTICE, "bind() failed: %s", strerror(errno));
        close(socketFd);
        umask(oldMask);
        errno = savedErrno;
        return -1;
    }
    FDLog(LOG_DEBUG, "bind() created %s", local.sun_path);

    if (listen(socketFd, kMaxConnections) == -1) {
        const int savedErrno = errno;
        FDLog(LOG_DEBUG, "listen() failed: %s", strerror(errno));
        close(socketFd);
        umask(oldMask);
        errno = savedErrno;
        return -1;
    }
    umask(oldMask);
    return socketFd;
}

int iTermAcquireAdvisoryLock(const char *path) {
    int fd;
    do {
        FDLog(LOG_DEBUG, "Attempting to lock %s", path);
        fd = open(path, O_CREAT | O_TRUNC | O_EXLOCK | O_NONBLOCK, 0600);
    } while (fd < 0 && errno == EINTR);
    if (fd < 0) {
        FDLog(LOG_DEBUG, "Failed: %s", strerror(errno));
        return -1;
    }
    FDLog(LOG_DEBUG, "Lock acquired");
    return fd;
}

