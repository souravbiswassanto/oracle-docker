#!/bin/bash
# LICENSE UPL 1.0
#
# Copyright (c) 1982-2022 Oracle and/or its affiliates. All rights reserved.
# 
# Since: November, 2016
# Author: gerald.venzl@oracle.com
# Description: Runs the Oracle Database inside the container
# 
# DO NOT ALTER OR REMOVE COPYRIGHT NOTICES OR THIS HEADER.
# 

########### Move DB files ############
function moveFiles {

   if [ ! -d "$ORACLE_BASE"/oradata/dbconfig/"$GDB_NAME" ]; then
      mkdir -p "$ORACLE_BASE"/oradata/dbconfig/"$GDB_NAME"/
   fi;

   mv "$ORACLE_BASE_CONFIG"/dbs/spfile"$ORACLE_SID".ora "$ORACLE_BASE"/oradata/dbconfig/"$GDB_NAME"/
   mv "$ORACLE_BASE_CONFIG"/dbs/orapw"$ORACLE_SID" "$ORACLE_BASE"/oradata/dbconfig/"$GDB_NAME"/
   mv "$ORACLE_BASE_HOME"/network/admin/sqlnet.ora "$ORACLE_BASE"/oradata/dbconfig/"$GDB_NAME"/
   mv "$ORACLE_BASE_HOME"/network/admin/listener.ora "$ORACLE_BASE"/oradata/dbconfig/"$GDB_NAME"/
   mv "$ORACLE_BASE_HOME"/network/admin/tnsnames.ora "$ORACLE_BASE"/oradata/dbconfig/"$GDB_NAME"/
   if [ -a "$ORACLE_HOME"/install/.docker_* ]; then
      mv "$ORACLE_HOME"/install/.docker_* "$ORACLE_BASE"/oradata/dbconfig/"$GDB_NAME"/
   fi;

   # oracle user does not have permissions in /etc, hence cp and not mv
   cp /etc/oratab "$ORACLE_BASE"/oradata/dbconfig/"$GDB_NAME"/

   symLinkFiles;
}

########### Symbolic link DB files ############
function symLinkFiles {

   if [ ! -L "$ORACLE_BASE_CONFIG"/dbs/spfile"$ORACLE_SID".ora ]; then
      ln -s "$ORACLE_BASE"/oradata/dbconfig/"$GDB_NAME"/spfile"$ORACLE_SID".ora "$ORACLE_BASE_CONFIG"/dbs/spfile"$ORACLE_SID".ora
   fi;

   if [ ! -L "$ORACLE_BASE_CONFIG"/dbs/orapw"$ORACLE_SID" ]; then
      ln -s "$ORACLE_BASE"/oradata/dbconfig/"$GDB_NAME"/orapw"$ORACLE_SID" "$ORACLE_BASE_CONFIG"/dbs/orapw"$ORACLE_SID"
   fi;

   if [ ! -L "$ORACLE_BASE_HOME"/network/admin/sqlnet.ora ]; then
      ln -s "$ORACLE_BASE"/oradata/dbconfig/"$GDB_NAME"/sqlnet.ora "$ORACLE_BASE_HOME"/network/admin/sqlnet.ora
   fi;

   if [ ! -L "$ORACLE_BASE_HOME"/network/admin/listener.ora ]; then
      ln -s "$ORACLE_BASE"/oradata/dbconfig/"$GDB_NAME"/listener.ora "$ORACLE_BASE_HOME"/network/admin/listener.ora
   fi;

   if [ ! -L "$ORACLE_BASE_HOME"/network/admin/tnsnames.ora ]; then
      ln -s "$ORACLE_BASE"/oradata/dbconfig/"$GDB_NAME"/tnsnames.ora "$ORACLE_BASE_HOME"/network/admin/tnsnames.ora
   fi;

   # oracle user does not have permissions in /etc, hence cp and not ln
   cp "$ORACLE_BASE"/oradata/dbconfig/"$GDB_NAME"/oratab /etc/oratab

}

########### Undoing the symbolic links ############
function undoSymLinkFiles {

   if [ -L $ORACLE_BASE_CONFIG/dbs/spfile$ORACLE_SID.ora ]; then
      rm $ORACLE_BASE_CONFIG/dbs/spfile$ORACLE_SID.ora
   fi;

   if [ -L $ORACLE_BASE_CONFIG/dbs/orapw$ORACLE_SID ]; then
      rm $ORACLE_BASE_CONFIG/dbs/orapw$ORACLE_SID
   fi;

   if [ -L $ORACLE_BASE_HOME/network/admin/sqlnet.ora ]; then
      rm $ORACLE_BASE_HOME/network/admin/sqlnet.ora
   fi;

   if [ -L $ORACLE_BASE_HOME/network/admin/listener.ora ]; then
      rm $ORACLE_BASE_HOME/network/admin/listener.ora
   fi;

   if [ -L $ORACLE_BASE_HOME/network/admin/tnsnames.ora ]; then
      rm $ORACLE_BASE_HOME/network/admin/tnsnames.ora
   fi;

}

function setupExistingDB {
  # Remove second control file, fix local_listener, make PDB auto open, enable EM global port
  # Create externally mapped oracle user for health check
  echo "Setting up ExistingDB"
  sqlplus / as sysdba << EOF
startup nomount;
ALTER SYSTEM SET control_files='$ORACLE_BASE/oradata/${GDB_NAME:-ORCL}/control01.ctl' scope=spfile;
shutdown immediate;
startup;
exit;
EOF
 echo "Done"
}

########### SIGINT handler ############
function _int() {
   echo "Stopping container."
   echo "SIGINT received, shutting down database!"
   sqlplus / as sysdba <<EOF
   shutdown immediate;
   exit;
EOF
   lsnrctl stop
}

########### SIGTERM handler ############
function _term() {
   echo "Stopping container."
   echo "SIGTERM received, shutting down database!"
   sqlplus / as sysdba <<EOF
   shutdown immediate;
   exit;
EOF
   lsnrctl stop
}

###################################
# !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!! #
############# MAIN ################
# !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!! #
###################################
echo "Started runOracle.sh......."
echo "SID =: ","$ORACLE_SID"
echo "GDB_NAME =: ","$GDB_NAME"
echo "BASE =: ","$ORACLE_BASE"
# Check whether container has enough memory
if [[ -f /sys/fs/cgroup/cgroup.controllers ]]; then
  memory=$(cat /sys/fs/cgroup/memory.max)
else
  memory=$(cat /sys/fs/cgroup/memory/memory.limit_in_bytes)
fi

# Default memory to 2GB, if not able to fetch memory restrictions from cgroups
export ALLOCATED_MEMORY=$((${memory:=2147483648}/1024/1024))

# Github issue #219: Prevent integer overflow,
# only check if memory digits are less than 11 (single GB range and below)
if [[ ${memory} != "max" && ${#memory} -lt 11 && ${memory} -lt 2147483648 ]]; then
   echo "Error: The container doesn't have enough memory allocated."
   echo "A database container needs at least 2 GB of memory."
   echo "You currently only have $ALLOCATED_MEMORY MB allocated to the container."
   exit 1;
fi

# Check that hostname doesn't container any "_"
# Github issue #711
if hostname | grep -q "_"; then
   echo "Error: The hostname must not container any '_'".
   echo "Your current hostname is '$(hostname)'"
fi;

# Set SIGINT handler
trap _int SIGINT

# Set SIGTERM handler
trap _term SIGTERM

# Default for ORACLE SID
if [ "$ORACLE_SID" == "" ]; then
   export ORACLE_SID=ORCLCDB
else
  # Make ORACLE_SID upper case
  # Github issue # 984
  export ORACLE_SID=${ORACLE_SID^^}

  # Check whether SID is no longer than 12 bytes
  # Github issue #246: Cannot start OracleDB image
  if [ "${#ORACLE_SID}" -gt 12 ]; then
     echo "Error: The ORACLE_SID must only be up to 12 characters long."
     exit 1;
  fi;

  # Check whether SID is alphanumeric
  # Github issue #246: Cannot start OracleDB image
  if [[ "$ORACLE_SID" =~ [^a-zA-Z0-9] ]]; then
     echo "Error: The ORACLE_SID must be alphanumeric."
     exit 1;
   fi;
fi;

# Setting up ORACLE_PWD if podman secret is passed on
if [ -e '/run/secrets/oracle_pwd' ]; then
   export ORACLE_PWD="$(cat '/run/secrets/oracle_pwd')"
fi

# Sanitizing env for XE
if [ "${ORACLE_SID}" = "XE" ]; then
   export ORACLE_PDB="XEPDB1"
   unset DG_OBSERVER_ONLY CLONE_DB STANDBY_DB
fi

# Creation of Observer only section
if [ "${DG_OBSERVER_ONLY}" = "true" ]; then
   if [ -z "${DG_OBSERVER_NAME}" ]; then
      # Auto generate the observer name if not given
      DG_OBSERVER_NAME="observer-$(openssl rand -hex 4)"
      export DB_OBSERVER_NAME
   fi
   export DG_OBSERVER_DIR=${ORACLE_BASE}/oradata/${DG_OBSERVER_NAME}

   # Calling the script to create observer
   "$ORACLE_BASE"/"$CREATE_OBSERVER_FILE" "$DG_OBSERVER_NAME" "$PRIMARY_DB_CONN_STR" "${ORACLE_PWD:?'ORACLE_PWD not set. Exiting...'}" "$DG_OBSERVER_DIR"

   if [ ! -f "$DG_OBSERVER_DIR/observer.log" ]; then
      # Display the content of nohup.out to show errors
      if [ -f "$DG_OBSERVER_DIR/nohup.out" ]; then
         cat "$DG_OBSERVER_DIR"/nohup.out
         echo "Observer is not able to start. Exiting..."
      else
         echo "Observer creation and startup fail !! Exiting..."
      fi
      exit 1
   else
      # Tail on observer log and wait (otherwise container will exit)
      echo "Data Guard observer started succesfully."
      echo "Tailing observer log..."
      tail -f "$DG_OBSERVER_DIR/observer.log" &
      childPID=$!
      wait $childPID
      exit 0
   fi
fi
echo "STANDBY_DB =: ","$STANDBY_DB"
# Read-only Oracle Home Config
ORACLE_BASE_CONFIG=$("$ORACLE_HOME"/bin/orabaseconfig)
export ORACLE_BASE_CONFIG
# Creation of the dataguard standby database
if [ "${STANDBY_DB}" = "true" ]; then
   # Unset CLONE_DB variable if set
   unset CLONE_DB
   if [ -z "${DG_OBSERVER_NAME}" ]; then
      DG_OBSERVER_NAME="observer_stby-$(openssl rand -hex 4)"
      export DG_OBSERVER_NAME
   fi
   export DG_OBSERVER_DIR=${ORACLE_BASE}/oradata/${DG_OBSERVER_NAME}

   # Trigger creation of standby database
   "$ORACLE_BASE"/"$DG_STBY_CREATE_FILE" "$PRIMARY_DB_CONN_STR" "${ORACLE_PWD:?'ORACLE_PWD not set. Exiting...'}"

   if [ -f "$DG_OBSERVER_DIR/nohup.out" ]; then
      cat "$DG_OBSERVER_DIR"/nohup.out
   fi

   # Validate creation
   "$ORACLE_BASE"/"$DG_PDB_VALIDATE_FILE"
   STATUS=$?
   if [ "$STATUS" -ne 0 ]; then
      echo "Standby creation and startup fail !! Exiting..."
      exit 1
   fi

   # Starting observer to monitor standby database
   "$ORACLE_BASE"/"$CREATE_OBSERVER_FILE" "$DG_OBSERVER_NAME" "$PRIMARY_DB_CONN_STR" "${ORACLE_PWD:?'ORACLE_PWD not set. Exiting...'}" "$DG_OBSERVER_DIR"

   if [ ! -f "$DG_OBSERVER_DIR/observer.log" ]; then
      echo "Observer creation and startup fail !! Exiting..."
      exit 1
   fi

   # Wait until the observer logs is created
   while [ ! -f "$DG_OBSERVER_DIR"/observer.log ]; do
      sleep 1
   done

   echo "Data Guard standby created succesfully."
   echo "Data Guard observer started succesfully."
   echo "Tailing observer log..."
   tail -f "$DG_OBSERVER_DIR/observer.log" &
   childPID=$!
   wait $childPID
   exit 0
fi

# Clone PDB from remote
if [ "${CLONE_DB}" = "true" ]; then
   # Creation of the clone database
   echo "Creating a clone PDB..."
   "$ORACLE_BASE"/"$CLONE_DB_FILE"
   STATUS=$?
   if [ "$STATUS" -ne 0 ]; then
      echo "Clone PDB creation fail !! Exiting..."
      exit 1
   fi
   echo "Clone PDB created succesfully."
fi

# this ORACLE_SID EXTN might be a problem.
# Check whether database already exists
echo "CHecking the problems"

if [ -f "$ORACLE_BASE"/oradata/.${ORACLE_SID}"${CHECKPOINT_FILE_EXTN}" ] && [ -d "$ORACLE_BASE"/oradata/"${GDB_NAME}" ]; then
   symLinkFiles;
   echo "It got here."
   if [ ! -d $ORACLE_BASE/admin/"$GDB_NAME"/adump ]; then
      mkdir -p $ORACLE_BASE/admin/$GDB_NAME/adump
   fi;

   setupExistingDB;
   echo "#########################"
   echo "DATABASE IS READY TO USE!"
   echo "#########################"
else
  echo "Oracle db creating"
   # Remove potential leftover database config files
   rm -rf "$ORACLE_BASE"/oradata/$GDB_NAME
   rm -rf "$ORACLE_BASE"/cfgtoollogs/dbca/$GDB_NAME
   rm -rf "$ORACLE_BASE"/admin/$GDB_NAME
   # Create database
   "$ORACLE_BASE"/"$CREATE_DB_FILE" $ORACLE_SID "$ORACLE_PDB" "$ORACLE_PWD" "$GDB_NAME" || exit 1;

   # Check whether database is successfully created
   "$ORACLE_BASE"/"$CHECK_DB_FILE"
   if [ $? -eq 0 ]; then
      # Create a checkpoint file if database is successfully created
      # Populate the checkpoint file with the current date to avoid timing issue when using NFS persistence in multi-replica mode
      echo "$(date -Iseconds)" > "$ORACLE_BASE"/oradata/.${ORACLE_SID}"${CHECKPOINT_FILE_EXTN}"
   fi

   # Move database operational files to oradata
   moveFiles;

   # Execute custom provided setup scripts
   "$ORACLE_BASE"/"$USER_SCRIPTS_FILE" "$ORACLE_BASE"/scripts/extensions/setup
   "$ORACLE_BASE"/"$USER_SCRIPTS_FILE" "$ORACLE_BASE"/scripts/setup

   # Execute custom provided TCPS setup script
   if [ "${ENABLE_TCPS}" = "true" ]; then
      "${ORACLE_BASE}"/"${CONFIG_TCPS_FILE}"
   fi

   # Check whether database is up and running
   "$ORACLE_BASE"/"$CHECK_DB_FILE"
   status=$?
   if [ $status -eq 0 ]; then
      echo "#########################"
      echo "DATABASE IS READY TO USE!"
      echo "#########################"

      # Execute startup script for extensions
      "$ORACLE_BASE"/"$USER_SCRIPTS_FILE" "$ORACLE_BASE"/scripts/extensions/startup

      # Execute custom provided startup scripts
      "$ORACLE_BASE"/"$USER_SCRIPTS_FILE" "$ORACLE_BASE"/scripts/startup

   else
      echo "#####################################"
      echo "########### E R R O R ###############"
      echo "DATABASE SETUP WAS NOT SUCCESSFUL!"
      echo "Please check output for further info!"
      echo "########### E R R O R ###############"
      echo "#####################################"
   fi;
fi

echo "The following output is now a tail of the alert.log:"
if [ "$1" = "--nowait" ]; then
   # Creating state-file for identifying container of the prebuiltdb extended image
   touch "${ORACLE_BASE}/oradata/${ORACLE_SID}/.prebuiltdb"
   exit $status;
fi

#echo $(ls -l "$ORACLE_BASE/diag/rdbms/")
#echo
#echo
#echo
#echo $(ls -l "$ORACLE_BASE/diag/rdbms/*/")
#echo
#echo
#echo $(ls -l "$ORACLE_BASE/diag/rdbms/*/*")
#echo
#echo $(ls -l "$ORACLE_BASE/diag/rdbms/*/*/trace/")
#sleep 500

tail -f "$ORACLE_BASE"/diag/rdbms/*/*/trace/alert*.log &
childPID=$!
wait $childPID
